// Frames are decoded on the device by the bundled ZXing reader.
(() => {
  const dialog = document.getElementById('camera-dialog');
  const video = dialog.querySelector('video');
  const status = dialog.querySelector('[role="status"]');
  const closeButton = dialog.querySelector('button');
  let scanning = false;

  window.oyudentScanCode = () => {
    if (scanning) return Promise.resolve(null);
    scanning = true;
    return new Promise(resolve => {
      let active = true;
      let stream;
      let frameTimer;
      const stop = () => {
        clearTimeout(frameTimer);
        if (stream) stream.getTracks().forEach(track => track.stop());
        video.pause();
        video.srcObject = null;
      };
      const finish = (code = null) => {
        if (!active) return;
        active = false;
        stop();
        document.removeEventListener('visibilitychange', visibilityChanged);
        window.removeEventListener('pagehide', dismiss);
        closeButton.onclick = null;
        dialog.oncancel = null;
        dialog.close();
        scanning = false;
        resolve(code);
      };
      const dismiss = () => finish();
      const visibilityChanged = () => { if (document.hidden) dismiss(); };
      closeButton.onclick = dismiss;
      dialog.oncancel = event => { event.preventDefault(); dismiss(); };
      document.addEventListener('visibilitychange', visibilityChanged);
      window.addEventListener('pagehide', dismiss);
      status.textContent = 'Камерын зөвшөөрөл хүлээж байна…';
      video.hidden = true;
      dialog.showModal();

      async function start() {
        if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
          status.textContent = 'Камер ашиглахын тулд HTTPS хаягаар эсвэл энэ компьютерийн localhost хаягаар нээнэ үү.';
          return;
        }
        try {
          const reader = new ZXing.BrowserMultiFormatReader();
          const opened = await navigator.mediaDevices.getUserMedia({
            audio: false,
            video: { facingMode: { ideal: 'environment' }, width: { ideal: 1280 }, height: { ideal: 720 } }
          });
          if (!active) { opened.getTracks().forEach(track => track.stop()); return; }
          stream = opened;
          video.srcObject = stream;
          video.hidden = false;
          await video.play();
          if (!active) return;
          status.textContent = 'Баркод эсвэл QR кодыг бүтнээр нь голлуулна уу.';
          function readFrame() {
            if (!active) return;
            if (video.readyState >= 2 && video.videoWidth && video.videoHeight) {
              let result;
              try {
                result = reader.decode(video).getText();
              } catch (e) {
                if (!(e instanceof ZXing.NotFoundException || e instanceof ZXing.ChecksumException || e instanceof ZXing.FormatException)) {
                  stop();
                  status.textContent = 'Дүрс уншиж чадсангүй. Камераа дахин нээж оролдоно уу.';
                  return;
                }
              }
              if (result && result.trim()) { finish(result.trim()); return; }
            }
            frameTimer = setTimeout(readFrame, 180);
          }
          readFrame();
        } catch (e) {
          if (!active) return;
          stop();
          const messages = {
            NotAllowedError: 'Камерын зөвшөөрөл хаалттай байна. Хөтчийн тохиргоонд камер ашиглахыг зөвшөөрнө үү.',
            NotFoundError: 'Камер олдсонгүй. Камер холбоод дахин оролдоно уу.',
            NotReadableError: 'Камер өөр програмд ашиглагдаж байж магадгүй. Камераа шалгана уу.'
          };
          status.textContent = messages[e.name] || 'Камерыг нээж чадсангүй. Камераа шалгаад дахин оролдоно уу.';
        }
      }
      start();
    });
  };
})();
