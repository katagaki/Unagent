browser.storage.local.get(["siteSettings", "globalViewport"], (result) => {
    // Defined in ua-state.js, which shares this content script world.
    const setting = unagentMatchingSiteSetting(result);
    const viewportToApply = (setting && setting.viewport) || result.globalViewport;

    if (viewportToApply) {
        applyViewport(viewportToApply);
    }
});

function applyViewport(viewport) {
    let existingViewport = document.querySelector('meta[name="viewport"]');
    if (existingViewport) {
        existingViewport.remove();
    }
    
    let viewportMeta = document.createElement('meta');
    viewportMeta.name = 'viewport';
    
    if (viewport === 'Desktop') {
        viewportMeta.content = 'width=1200, initial-scale=1.0';
    } else if (viewport === 'Tablet') {
        viewportMeta.content = 'width=820, initial-scale=1.0';
    } else if (viewport === 'Mobile') {
        viewportMeta.content = 'width=390, initial-scale=1.0';
    }
    
    if (viewportMeta.content) {
        document.head.insertBefore(viewportMeta, document.head.firstChild);
    }
}

let sending = browser.runtime.sendMessage({});
sending.then(null, null);
