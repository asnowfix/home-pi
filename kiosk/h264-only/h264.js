// Report VP8, VP9, AV1 and WebM video as unsupported, so that the player picks H.264.
// Audio types are left alone.
(() => {
  const blocked = (type) => /^video\//i.test(String(type)) && /webm|vp8|vp9|vp09|av01/i.test(String(type));

  const wrap = (owner, name, refusal) => {
    if (!owner || !owner[name]) return;
    const original = owner[name];
    owner[name] = function (type) {
      return blocked(type) ? refusal : original.apply(this, arguments);
    };
  };
  wrap(window.MediaSource, "isTypeSupported", false);
  wrap(window.ManagedMediaSource, "isTypeSupported", false);
  wrap(window.HTMLMediaElement && HTMLMediaElement.prototype, "canPlayType", "");

  const capabilities = navigator.mediaCapabilities;
  if (capabilities && capabilities.decodingInfo) {
    const original = capabilities.decodingInfo.bind(capabilities);
    capabilities.decodingInfo = (config) => {
      const type = config && config.video && config.video.contentType;
      return type && blocked(type)
        ? Promise.resolve({ supported: false, smooth: false, powerEfficient: false, configuration: config })
        : original(config);
    };
  }
})();
