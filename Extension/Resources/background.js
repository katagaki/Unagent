const supportedResourceTypes = [
    "main_frame", "sub_frame", "stylesheet", "script", "image",
    "font", "xmlhttprequest", "ping", "media", "websocket", "other"
];

// Report to the native app on install/enable/update and on Safari launch, so
// onboarding can mark "extension enabled" without waiting for a page load.
function reportEnabled() {
    browser.runtime.sendNativeMessage({function: "reportEnabled"}, null);
}
browser.runtime.onInstalled.addListener(reportEnabled);
browser.runtime.onStartup.addListener(reportEnabled);

// Register MAIN-world scripts (Safari exposes world:"MAIN" only via registerContentScripts).
async function registerUserAgentOverride() {
    const script = {
        id: "unagent-ua-override",
        js: ["ua-override.js", "browser-emulation.js"],
        // "*://*/*" not "<all_urls>": must stay within granted host_permissions.
        matches: ["*://*/*"],
        runAt: "document_start",
        allFrames: true,
        world: "MAIN"
    };
    try {
        const existing = await browser.scripting.getRegisteredContentScripts({
            ids: ["unagent-ua-override"]
        });
        if (existing.length > 0) {
            // Update in place so upgrades pick up newly added scripts.
            await browser.scripting.updateContentScripts([script]);
            return;
        }
        await browser.scripting.registerContentScripts([script]);
    } catch (error) {
        console.error("Failed to register user-agent override content script", error);
    }
}
browser.runtime.onInstalled.addListener(registerUserAgentOverride);
browser.runtime.onStartup.addListener(registerUserAgentOverride);
// Top-level call covers service-worker wakes, when neither event fires.
registerUserAgentOverride();

browser.runtime.onMessage.addListener((request, sender, sendResponse) => {
    let currentSchemaVersion = 7;

    // Content script runs only after website access is granted; tell the app so
    // onboarding can confirm full setup.
    browser.runtime.sendNativeMessage({function: "reportActivation"}, null);

    syncFromApp(currentSchemaVersion, sender.tab);
    return true;
});

async function syncFromApp(currentSchemaVersion, tab) {
    const { schemaVersion } = await browser.storage.local.get(["schemaVersion"]);
    const requiresReset = schemaVersion == null || schemaVersion < currentSchemaVersion;
    if (requiresReset) {
        console.log("Resetting all settings after schema version updated");
        await resetAllSettings(currentSchemaVersion);
    }

    console.log("Extension asking native app whether it should update");
    const response = await browser.runtime.sendNativeMessage({function: "shouldExtensionUpdate"});
    if (requiresReset || response["shouldExtensionUpdate"] === true) {
        console.log("Extension updating settings from app");
        // Ack only after updateSettings() finishes; acking early let a suspended
        // service worker drop the update with the flag already cleared.
        await updateSettings(tab);
        console.log("Extension telling native app settings were updated");
        browser.runtime.sendNativeMessage({function: "hasExtensionUpdated"}, null);
    } else {
        console.log("Extension will not update settings from app")
    }
}

// A rule Safari rejects must not stop the remaining settings from syncing.
async function updateRules(options) {
    try {
        await browser.declarativeNetRequest.updateDynamicRules(options);
    } catch (error) {
        console.error("Failed to update rules", error);
    }
}

async function resetAllSettings(currentSchemaVersion) {
    const rules = await browser.declarativeNetRequest.getDynamicRules();
    await updateRules({ removeRuleIds: rules.map((rule) => rule.id) });
    await browser.storage.local.remove([
        "userAgent", "globalViewport", "globalEmulation", "siteSettings", "viewportSettings"
    ]);
    await browser.storage.local.set({schemaVersion: currentSchemaVersion});
}

async function updateSettings(tab) {
    // Read from storage.local (no global localStorage in the MV3 background context).
    const stored = await browser.storage.local.get(["userAgent", "globalViewport", "globalEmulation", "siteSettings"]);
    const response = await browser.runtime.sendNativeMessage({function: "getSettings"});
    let hasConfigBeenUpdated = false;
    if ("userAgent" in response && stored.userAgent !== response["userAgent"]) {
        await setUserAgent(response["userAgent"]);
        hasConfigBeenUpdated = true;
    }
    if ("globalViewport" in response && stored.globalViewport !== response["globalViewport"]) {
        await setGlobalViewport(response["globalViewport"]);
        hasConfigBeenUpdated = true;
    }
    if ("globalEmulation" in response && stored.globalEmulation !== response["globalEmulation"]) {
        await setGlobalEmulation(response["globalEmulation"]);
        hasConfigBeenUpdated = true;
    }
    if ("siteSettings" in response) {
        // An empty string means every site setting was removed.
        const siteSettings = JSON.parse(response["siteSettings"] || "[]");
        if (siteSettingsKey(stored.siteSettings) !== siteSettingsKey(siteSettings)) {
            await setSiteSettings(siteSettings);
            hasConfigBeenUpdated = true;
        }
    }
    if (hasConfigBeenUpdated && response["autoRefreshEnabled"] === "true" && tab) {
        setTimeout(() => {
            browser.tabs.reload(tab.id);
        }, 500);
    }
}

async function setUserAgent(userAgent) {
    if (userAgent != "") {
        let rule = {
            id: 9999,
            priority: 1,
            condition: {
                urlFilter: "*",
                resourceTypes: supportedResourceTypes
            },
            action: {
                type: "modifyHeaders",
                requestHeaders: [
                    {
                        header: "User-Agent",
                        operation: "set",
                        value: userAgent
                    }
                ]
            }
        };
        await updateRules({
            removeRuleIds: [9999],
            addRules: [rule]
        });
    } else {
        await updateRules({
            removeRuleIds: [9999]
        });
    }
    await browser.storage.local.set({userAgent: userAgent});
}

async function setGlobalViewport(viewport) {
    await browser.storage.local.set({globalViewport: viewport});
}

async function setGlobalEmulation(emulation) {
    await browser.storage.local.set({globalEmulation: emulation});
}

async function setSiteSettings(siteSettings) {
    const rules = await browser.declarativeNetRequest.getDynamicRules();
    await updateRules({
        removeRuleIds: rules.map((rule) => rule.id).filter((id) => id != 9999)
    });
    let ruleId = 1;
    for (const siteSetting of siteSettings) {
        let rule = {
            id: ruleId,
            priority: ruleId + 1,
            condition: {
                urlFilter: "||" + siteSetting.domain,
                resourceTypes: supportedResourceTypes
            },
            action: {
                type: "modifyHeaders",
                requestHeaders: [
                    {
                        header: "User-Agent",
                        operation: "set",
                        value: siteSetting.userAgent
                    }
                ]
            }
        };
        await updateRules({
            removeRuleIds: [ruleId],
            addRules: [rule]
        });
        ruleId += 1;
    }
    await browser.storage.local.set({siteSettings: siteSettings});
}

// Order matters: later entries win when domains overlap.
function siteSettingsKey(siteSettings) {
    return JSON.stringify((siteSettings || []).map((setting) => [
        setting.domain, setting.userAgent, setting.viewport || "", setting.emulation || ""
    ]));
}
