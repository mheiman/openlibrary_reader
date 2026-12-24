if (window.__olMenuToggleInstalled) {
  console.log('menu_toggle.js already installed');
} else {
  window.__olMenuToggleInstalled = true;

// Tell the app when the loan is returned from inside the reader ("Return now"
// in the loan banner), so it can drop the loan badge straight away rather
// than wait for the loans API, which can be stale. The banner POSTs FormData
// {action: 'return_loan', identifier} to /services/loans/loan with the global
// fetch, and on success navigates away; the message is posted before the
// response is handed back, so it goes out before that navigation.
(function() {
    var originalFetch = window.fetch;
    if (typeof originalFetch !== 'function') return;

    window.fetch = function(input, init) {
        var url = typeof input === 'string' ? input : (input && input.url) || '';
        var body = init && init.body;
        var isReturn = url.indexOf('/services/loans/loan') !== -1 &&
            typeof FormData !== 'undefined' && body instanceof FormData &&
            body.get('action') === 'return_loan';
        var result = originalFetch.apply(this, arguments);
        if (!isReturn) return result;

        var identifier = body.get('identifier');
        return result.then(function(response) {
            return response.clone().json().then(function(data) {
                if (response.ok && data && data.success) {
                    OLReader.postMessage(JSON.stringify(
                        {type: 'LoanReturned', identifier: identifier}));
                }
            }).catch(function() {}).then(function() { return response; });
        });
    };
})();

function attachHandlers() {
    if ($(document.body).hasClass("OLReaderInited")) return;

    $.fn.bindFirst = function(name, fn) {
        this.on(name, fn);
        this.each(function() {
            var handlers = $._data(this, 'events')[name.split('.')[0]];
            var handler = handlers.pop();
            handlers.splice(0, 0, handler);
        });
    };

    // Handle tap outside page image
    $("#BookReader").on('click', function (e) {
        if ($(e.target).hasClass("br-mode-2up__root") ||
            $(e.target).hasClass("br-mode-1up__root") ||
            $(e.target).hasClass("BRpageview") ) {
                toggleNav('web');
        }
    });

    $('button').on('click', function (e) {
        var name = $(this).text().trim();
        OLReader.postMessage(JSON.stringify({type: name}));
    });

    (function(){
        var proxied = br.getIdealSpreadSize;
        br.getIdealSpreadSize = function() {
            var data = proxied.apply(this, arguments);
            if ($("#BookReader").hasClass("readerFullScreen")) {
                data.height = data.height > 1 ? data.height + 15 : 1;
                data.width = data.width > 1 ? data.width + 11 : 1;
            }
            return data;
        };
    })();

    let touchStart = [];
    let touchEnd = [];

    $("#IABookReaderWrapper").on('touchstart', function (e) {
        //console.log("targetTouches=" + e.originalEvent.targetTouches.length);
        if (br.mode === 2 && e.originalEvent.targetTouches.length == 1) {
            touchStart = e.originalEvent.targetTouches[0];
        }
    });

    $("#IABookReaderWrapper").on('touchend', function (e) {
        //console.log("changedTouches=" + e.originalEvent.changedTouches.length);
        if (br.mode === 2 && e.originalEvent.changedTouches.length == 1) {
            touchEnd = e.originalEvent.changedTouches[0];
            //console.log("Y=" + Math.abs(touchStart.screenY - touchEnd.screenY));
            //console.log("X=" + Math.abs(touchStart.screenX - touchEnd.screenX));
            if (Math.abs(touchStart.screenY - touchEnd.screenY) < Math.abs(touchStart.screenX - touchEnd.screenX)) {
                if (touchEnd.screenX < touchStart.screenX) br.right();
                if (touchEnd.screenX > touchStart.screenX) br.left();
            }
        }
    });

    if (br.mode === 2) br.trigger("2PageViewSelected");
    $(document.body).addClass("OLReaderInited");
    // Disable BookReader's own chrome auto-hiding in every mode: the app
    // shows and hides the chrome itself via toggleNav(), and the two fight.
    // (BookReader also misjudges iPadOS WKWebView as hover-capable, so it
    // would auto-hide even in 2up, where it's meant to be off for touch.)
    if (typeof br.shouldAutoHideChrome === 'function') {
        br.shouldAutoHideChrome = function() { return false; };
        if (typeof br.updateChromeAutoHiding === 'function') br.updateChromeAutoHiding();
        if (typeof br.resizeBRcontainer === 'function') br.resizeBRcontainer();
    }
}

function attachLeafEdgeHandler() {
    console.log('attachLeafEdgeHandler');
    setTimeout(function() {
        if (!$("br-leaf-edges").length || $("div.br-mode-2up__book").hasClass("hasPageChangeDialog")) return;
        $("div.br-mode-2up__book").bindFirst('click', e => {
            if ($(e.target).hasClass("br-mode-2up__leafs")) {
                $(br.twoPagePopUp).hide();
                if (!confirm("Change page?")) {
                    e.stopImmediatePropagation();
                    return false;
                }
            }
        });
        $("div.br-mode-2up__book").addClass("hasPageChangeDialog");
    }, 2000);
}

function getTheaterNavElements() {
    // ia-book-theater → ia-bookreader → iaux-item-navigator (shadow DOM chain)
    const theater = $("ia-book-theater")[0];
    if (!theater?.shadowRoot) return null;
    const iaBookreader = theater.shadowRoot.firstElementChild; // ia-bookreader
    if (!iaBookreader?.shadowRoot) return null;
    const itemNav = iaBookreader.shadowRoot.firstElementChild; // iaux-item-navigator
    if (!itemNav?.shadowRoot) return null;
    return {
        nav: itemNav.shadowRoot.querySelector('nav'),
    };
}

function toggleNav(source) {
    console.log('toggleNav(' + source + ')');
    const els = getTheaterNavElements();
    if ($("#BookReader").hasClass("readerFullScreen")) {
     OLReader.postMessage(JSON.stringify({type: 'ShowingNav'}));
     //tools
     if (els?.nav) $(els.nav).show();
     //header (loan banner) - see ia_reader.css
     $(document.body).removeClass("olNavHidden");
     //footer
     if ($("div.BRfooter").is(":hidden")) $("div.BRfooter").fadeToggle("slow");
    } else {
     OLReader.postMessage(JSON.stringify({type: 'HidingNav'}));
     br.onePage.autofit = 'height';
     //tools
     if (els?.nav) $(els.nav).hide();
     //header (loan banner) - hidden via a CSS rule in ia_reader.css rather
     //than by hiding iaux-item-navigator's header slot: the navigator rewrites
     //that slot's inline style when its height changes, which immediately
     //undid display:none.
     $(document.body).addClass("olNavHidden");
     //footer
     if ($("div.BRfooter").is(":visible")) $("div.BRfooter").fadeToggle("slow");
    }
    $("#BookReader").toggleClass("readerFullScreen");
}

// Apply saved visual adjustments from Dart
function applyVisualAdjustments(adjustments, depth=0) {
    if (depth > 10) {
        console.log('applyVisualAdjustments: max depth reached');
        return;
    }
    try {
        const theater = $("ia-book-theater")[0];
        if (!theater || !theater.shadowRoot) {
            setTimeout(function() { applyVisualAdjustments(adjustments, depth + 1); }, 500);
            return;
        }
        const iaBookreader = theater.shadowRoot.firstElementChild; // ia-bookreader
        if (!iaBookreader || !iaBookreader.menuProviders || !iaBookreader.menuProviders['visualAdjustments']) {
            setTimeout(function() { applyVisualAdjustments(adjustments, depth + 1); }, 500);
            return;
        }

        const vaProvider = iaBookreader.menuProviders['visualAdjustments'];
        if (adjustments.options) {
            vaProvider.component.values[0] = adjustments.options;
        }
        if (adjustments.activeCount !== undefined) {
            vaProvider.activeCount = adjustments.activeCount;
        }
        // Trigger the adjustment change to apply the settings
        vaProvider.onAdjustmentChange({detail: adjustments});
        console.log('Visual adjustments applied successfully');
    } catch (e) {
        console.log('applyVisualAdjustments error: ' + e);
        setTimeout(function() { applyVisualAdjustments(adjustments, depth + 1); }, 500);
    }
}

document.addEventListener('BookReader:PostInit', (e) => {
    OLReader.postMessage(JSON.stringify({type: 'PostInit'}));
    console.log('BookReader:PostInit');
    attachHandlers();
});

document.addEventListener('BRJSIA:PostInit', (e) => {
    OLReader.postMessage(JSON.stringify({type: 'PostInit'}));
    console.log('BRJSIA:PostInit');
    attachHandlers();
    // Handle case of br.init never being called on some devices
    setTimeout(function() {
        if (br.init.initComplete !== true) {
            console.log('Re-initing bookreader');
            br.init();
        }
    }, 2000);
});

const loadPage = new Event('loadPage');

document.addEventListener('loadPage', (e) => {
    setTimeout(function() {
        if (!$("br-leaf-edges").length || $("div.br-mode-2up__book").hasClass("hasPageChangeDialog")) return;
        $("div.br-mode-2up__book").bindFirst('click', e => {
            if ($(e.target).hasClass("br-mode-2up__leafs")) {
                $(br.twoPagePopUp).hide();
                if (!confirm("Change page?")) {
                    e.stopImmediatePropagation();
                    return false;
                }
            }
        });
        $("div.br-mode-2up__book").addClass("hasPageChangeDialog");
    }, 2000);
});

document.addEventListener('BookReader:resize', (e) => {
    console.log('BookReader:resize');
    if (br.mode === 2) br.trigger("2PageViewSelected");
});

document.addEventListener('IABookReader:BrowsingHasExpired', (e) => {
    console.log('IABookReader:BrowsingHasExpired');
    OLReader.postMessage(JSON.stringify({type: 'LoanExpired'}));
});

document.addEventListener('visualAdjustmentOptionChanged', (e) => {
    OLReader.postMessage(JSON.stringify({type: 'visualAdjustmentOptionChanged', detail: e.detail }));
    // Also send in format for saving/restoring
    OLReader.postMessage(JSON.stringify({
        type: 'VisualAdjustmentsChanged',
        adjustments: {
            options: e.detail.options,
            activeCount: e.detail.activeCount
        }
    }));
});

/* Handle case where error message loads instead of Bookreader */
if (!document.getElementById('BookReader')) {
    OLReader.postMessage(JSON.stringify({type: 'NoReader'}));
}

/* Handle case where Bookreader initialization is complete before this script loads */
if (typeof br != "undefined" && br.init.initComplete === true) {
    OLReader.postMessage(JSON.stringify({type: 'PostInit'}));
    attachHandlers();
    console.log('Init already complete');
}

console.log('Javascript loaded');
}