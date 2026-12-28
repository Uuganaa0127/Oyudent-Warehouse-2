// This page only submits the decoded text to the local app that opened it.
(async () => {
  const mn = new URLSearchParams(location.search).get('lang') === 'mn';
  document.documentElement.lang = mn ? 'mn' : 'en';
  const outcome = document.getElementById('scan-outcome');
  const expired = mn
    ? 'Холболт тасарсан. Агуулахын програмаас дахин уншуулна уу.'
    : 'Scanner disconnected. Start a new scan in Warehouse.';
  outcome.textContent = expired;
  if (location.hostname !== '127.0.0.1' || !/^\/[\w-]{32}\/desktop_scan\.html$/.test(location.pathname)) return;

  const options = { mode: 'same-origin', cache: 'no-store', credentials: 'omit' };
  let polling = true;
  let timer;
  async function checkSession() {
    try {
      const response = await fetch('pending', { ...options, method: 'HEAD' });
      if (!response.ok) throw new Error();
      if (polling) timer = setTimeout(checkSession, 1500);
      return polling;
    } catch {
      if (polling) {
        polling = false;
        window.oyudentCancelScan();
        outcome.textContent = expired;
      }
      return false;
    }
  }

  outcome.textContent = mn ? 'Камер нээж байна…' : 'Opening camera…';
  if (!await checkSession()) return;
  try {
    const code = await window.oyudentScanCode(mn);
    if (!polling) return;
    polling = false;
    clearTimeout(timer);
    const response = await fetch('result', {
      ...options, method: 'POST', keepalive: true,
      headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: code || ''
    });
    if (!response.ok) throw new Error();
    outcome.textContent = code
      ? (mn ? 'Код уншлаа. Агуулахын програм руу буцна уу.' : 'Code scanned. Return to Warehouse.')
      : (mn ? 'Цуцаллаа. Агуулахын програм руу буцна уу.' : 'Scan cancelled. Return to Warehouse.');
    window.close();
  } catch {
    polling = false;
    clearTimeout(timer);
    outcome.textContent = expired;
  }
})();
