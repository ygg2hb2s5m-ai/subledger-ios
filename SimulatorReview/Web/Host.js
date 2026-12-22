// Small bridge for the bundled demo. Navigation, artwork, billing and UI stay in v52.
(() => {
  'use strict';
  const root = document.documentElement;
  const shell = document.getElementById('shell-'+root.dataset.app);
  document.body.insertBefore(shell.content,document.body.firstChild);
  document.querySelectorAll('template[id^="shell-"]').forEach(t=>t.remove());
  const standard = root.dataset.app === 'iPhone';
  const send = (action, payload = {}) => {
    const bridge = window.webkit?.messageHandlers?.orbidue;
    if (!bridge) return false;
    bridge.postMessage({ action, ...payload });
    return true;
  };
  const theme = document.querySelector('meta[name="theme-color"]');
  function updateAppearance() {
    const light = standard && root.hasAttribute('data-focus') && theme.content === '#f6f7fb';
    root.toggleAttribute('data-host-light', light);
    send('appearance', { light, duo: !standard });
  }
  new MutationObserver(updateAppearance).observe(theme, {attributes:true,attributeFilter:['content']});
  document.addEventListener('DOMContentLoaded', updateAppearance);
  window.addEventListener('pageshow', updateAppearance);
  if (!navigator.vibrate && window.webkit?.messageHandlers?.orbidue) {
    Object.defineProperty(navigator, 'vibrate', { value: () => send('selection') });
  }
  if (!standard) {
    const stage = document.querySelector('.duo-canvas');
    stage.addEventListener('dblclick', event => {
      if (event.target === stage) window.orbidueHost.toggleTools();
    });
  }
  window.orbidueHost = Object.freeze({
    shareCSV(filename, csv) { return send('exportCSV', {filename, csv}); },
    toggleTools() {
      root.toggleAttribute('data-focus');
      updateAppearance();
      window.dispatchEvent(new Event('resize'));
    },
    // Do not report a successful load until the app has created the actual navigation.
    readiness() {
      const pose = document.getElementById('dc-phone')?.dataset.pose;
      const tabs = document.querySelectorAll('#dc-tabs [data-tab]').length;
      const covers = Object.keys(window.orbidueCovers || {}).length;
      const view = document.getElementById('dc-view');
      const ready = tabs === 5 && covers === 72 && !!view?.childElementCount && !!pose;
      return {ready, pose:pose || '', tabs, covers};
    }
  });
})();
