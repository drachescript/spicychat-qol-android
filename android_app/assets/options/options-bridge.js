/**
 * Chrome API shim for the Android copy of the real SpicyChat QOL options page.
 */
(() => {
  "use strict";

  if (window.__spicyChatQolOptionsBridgeInstalled) return;
  window.__spicyChatQolOptionsBridgeInstalled = true;

  window.__spicyChatQolAndroidApp = true;
  window.__spicyChatQolAndroidWebView = true;
  window.__spicyChatQolAndroidCapabilities = Object.freeze({
    dedicatedApp: true,
    singleWebView: true,
    browserTabs: false,
    backgroundTabs: false,
    backgroundAlarms: false,
    nativeFileSave: true,
    nativeFilePicker: true,
    androidChatTabs: true,
    largeLocalStorage: true,
    chromeStoragePromiseApi: true,
    nativeDownloadsApi: true,
    contentRuntimeMessaging: true,
    optionsRuntimeDiagnostics: true,
    syntheticActiveTabForOptions: true,
    nativeClipboard: true,
    generatedDownloadBridge: true
  });

  try {
    document.documentElement?.setAttribute("data-spicychat-qol-android", "1");
  } catch {}

  const call = (name, ...args) => new Promise((resolve, reject) => {
    const invoke = () => {
      const bridge = window.flutter_inappwebview;
      if (!bridge?.callHandler) {
        reject(new Error("Flutter bridge is unavailable"));
        return;
      }
      bridge.callHandler(name, ...args).then(resolve, reject);
    };

    if (window.flutter_inappwebview?.callHandler) {
      invoke();
      return;
    }

    let finished = false;
    const ready = () => {
      if (finished) return;
      finished = true;
      invoke();
    };

    window.addEventListener("flutterInAppWebViewPlatformReady", ready, { once: true });
    setTimeout(() => {
      if (finished) return;
      finished = true;
      invoke();
    }, 1500);
  });

  const nativeFetch = window.fetch.bind(window);

  const _storageListeners = [];

  function valuesEqual(a, b) {
    if (a === b) return true;
    try { return JSON.stringify(a) === JSON.stringify(b); }
    catch { return false; }
  }

  function emitStorageChanges(changes) {
    if (!changes || typeof changes !== "object" || !Object.keys(changes).length) return;
    for (const listener of [..._storageListeners]) {
      try { listener(changes, "local"); }
      catch (error) {
        console.warn("[DS Options Bridge] storage listener error", error);
      }
    }
  }


  // Android WebView does not reliably allow fetch(file://...) from a local
  // Flutter asset page. The desktop options page uses runtime.getURL() + fetch
  // for CHANGELOG.md, so serve known bundled text assets through Flutter.
  window.fetch = function (input, init) {
    const rawUrl = typeof input === "string" ? input : String(input?.url || "");
    let pathname = rawUrl;
    try {
      const resolved = new URL(rawUrl, location.href);
      pathname = resolved.pathname || rawUrl;
    } catch {}

    const name = pathname.split("/").pop()?.split(/[?#]/, 1)[0] || "";
    if (name === "CHANGELOG.md" || name === "CHANGELOG-LEGACY.md" || name === "features.md") {
      return call("optionsReadBundledText", name).then(text => {
        if (typeof text !== "string") {
          return new Response("", { status: 404, statusText: "Not Found" });
        }
        return new Response(text, {
          status: 200,
          headers: { "Content-Type": "text/plain; charset=utf-8" }
        });
      });
    }

    return nativeFetch(input, init);
  };

  function parseStored(raw) {
    try { return typeof raw === "string" ? JSON.parse(raw) : (raw || {}); }
    catch { return {}; }
  }

  function checkedStorageReply(raw) {
    const value = typeof raw === 'string' ? JSON.parse(raw) : raw;
    if (!value || typeof value !== 'object' || value.__dsAndroidStorageError === true || value.ok === false) {
      throw Error(value?.error || 'storage-read-failed');
    }
    return value;
  }
  function checkedStorageMutation(raw) {
    const result = checkedStorageReply(raw);
    if (result.ok !== true) throw Error('storage-write-unconfirmed');
    return result;
  }
  function storageResult(promise, callback) {
    if (typeof callback !== 'function') return promise;
    return promise.then(callback, error => {
      const previous = runtime.lastError;
      runtime.lastError = {message:String(error?.message || error)};
      try { callback(undefined); } finally { runtime.lastError = previous; }
    });
  }
  window.__dsAndroidCloudCompareSet = async (expected,payload) => {
    const raw = await call("optionsCompareCloudStorage", JSON.stringify(expected), JSON.stringify(payload));
    const result = checkedStorageReply(raw);
    if (result?.ok !== true) return false;
    emitStorageChanges(result.changes);
    return true;
  };
  window.__dsAndroidConfirmLocalBulkRemove = async (key,ids) => {
    const raw = await call('optionsConfirmLocalBulkRemoval',key,JSON.stringify(ids));
    const value = typeof raw==='string'?JSON.parse(raw):raw;
    if(value?.cancelled) return null;
    const result = checkedStorageReply(value);
    if (result.ok !== true || !result.changes?.[key]?.newValue) throw Error(result.error || 'Bulk removal not confirmed');
    emitStorageChanges(result.changes);
    return result.changes[key].newValue;
  };
  const storageLocal = {
    get(keys, callback) {
      const promise = call("optionsStorageGet", JSON.stringify(keys ?? null))
        .then(raw => {
          const result = checkedStorageReply(raw);
          if (Array.isArray(result)) throw Error('storage-read-failed');
          return result;
        });
      return storageResult(promise, callback);
    },

    set(obj, callback) {
      const next = obj && typeof obj === "object" ? obj : {};
      const promise = call("optionsStorageSetWithChanges", JSON.stringify(next)).then(raw => {
        const result = checkedStorageMutation(raw);
        if (!result.changes || typeof result.changes !== "object" || Array.isArray(result.changes)) {
          throw Error("storage-write-delta-unconfirmed");
        }
        emitStorageChanges(result.changes);
      });
      return storageResult(promise, callback);
    },

    remove(keys, callback) {
      const list = Array.isArray(keys) ? keys.map(String) : [String(keys ?? "")].filter(Boolean);
      const promise = call("optionsStorageRemoveWithChanges", JSON.stringify(list)).then(raw => {
        const result = checkedStorageMutation(raw);
        if (!result.changes || typeof result.changes !== 'object' || Array.isArray(result.changes)) {
          throw Error('storage-removal-delta-unconfirmed');
        }
        emitStorageChanges(result.changes);
      });
      return storageResult(promise, callback);
    },

    clear(callback) {
      const promise = storageLocal.get(null).then(before =>
        call("optionsStorageClear").then(raw => {
          checkedStorageMutation(raw);
          const changes = {};
          for (const [key, oldValue] of Object.entries(before || {})) {
            changes[key] = { oldValue };
          }
          emitStorageChanges(changes);
        })
      );
      return storageResult(promise, callback);
    },

    getBytesInUse(keys, callback) {
      const promise = call("optionsStorageGetBytesInUse", JSON.stringify(keys ?? null))
        .then(bytes => typeof bytes === "number" && Number.isFinite(bytes) && bytes >= 0 ? bytes : null)
        .catch(() => null);
      if (callback) promise.then(callback);
      return promise;
    },

    getKeys(callback) {
      // DS_ANDROID_V061_KEYLIST: native key enumeration avoids transferring large backups,
      // creator metadata and every other storage value to JavaScript.
      // Keep the old path as a compatibility fallback only.
      const promise = call("optionsStorageGetKeys").then(raw => {
        const keys = checkedStorageReply(raw);
        if (!Array.isArray(keys) || keys.some(key => typeof key !== 'string')) throw Error('storage-read-failed');
        return keys;
      });
      return storageResult(promise, callback);
    }
  };

  const storageOnChanged = {
    addListener(listener) {
      if (typeof listener === "function" && !_storageListeners.includes(listener)) {
        _storageListeners.push(listener);
      }
    },
    removeListener(listener) {
      const index = _storageListeners.indexOf(listener);
      if (index >= 0) _storageListeners.splice(index, 1);
    },
    hasListener(listener) {
      return _storageListeners.includes(listener);
    }
  };


  function androidPlatformInfo() {
    return {
      os: "android",
      arch: "arm64",
      nacl_arch: "arm64"
    };
  }

  function queryAndroidMainTab() {
    return call("optionsMainTabQuery")
      .then(tab => (tab && typeof tab === "object") ? tab : null)
      .catch(() => null);
  }

  function sendAndroidMainTabMessage(message) {
    // DS_ANDROID_QOL_032_LARGE_PROTOCOL_V1: decode the serialized native
    // response only once in the destination WebView, not on the Flutter UI.
    if (String(message?.type || "").startsWith("DS_SCT_")) {
      return Promise.resolve({ ok: false, status: "unsupported-on-android" });
    }
    return call(
      "optionsMainTabMessage",
      JSON.stringify(message ?? null)
    ).then(response => {
      if (message?.type === "DS_LARGE_STORAGE_GET" && typeof response === "string") {
        return JSON.parse(response);
      }
      return response;
    }).catch(() => null);
  }

  const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

  function androidEnvironmentSnapshot() {
    return {
      android: true,
      webview: true,
      installedApp: true,
      displayMode: "standalone",
      firefox: false,
      waterfox: false,
      opera: false,
      chromium: true,
      dedicatedApp: true
    };
  }

  function normalizePageDiagnostics(raw) {
    let value = raw;

    if (typeof value === "string") {
      try { value = JSON.parse(value); }
      catch { return null; }
    }

    // Be tolerant of either a direct content response or a bridge envelope.
    if (
      value &&
      typeof value === "object" &&
      value.ok === true &&
      Object.prototype.hasOwnProperty.call(value, "response")
    ) {
      value = value.response;
    }

    // Native dispatch failures and lightweight probes are not full
    // runtime snapshots. Never mark them as live performance data.
    if (!value || typeof value !== "object" || value.ok === false || value.error) return null;

    return {
      ...value,
      androidEnvironment: {
        ...(value.androidEnvironment || {}),
        ...androidEnvironmentSnapshot()
      }
    };
  }

  async function queryAndroidMainTabWithRetry() {
    const delays = [0, 80, 180, 320];
    for (const delay of delays) {
      if (delay) await wait(delay);
      const tab = await queryAndroidMainTab();
      if (tab?.url) return tab;
    }
    return null;
  }

  // DS_ANDROID_V072_LIGHT_DIAGNOSTIC_PROBE: one cheap readiness check, then
  // at most one explicitly requested full snapshot. Old shared bundles that
  // predate the light protocol get one legacy full request. Never keep
  // retrying a heavy snapshot while the Android renderer is struggling.
  // DS_ANDROID_DIAGNOSTIC_RELAY_V1: keep native failure categories visible.
  function androidDiagnosticFailure(raw) {
    let result = raw;
    if (typeof result === "string") {
      try { result = JSON.parse(result); } catch { return "diagnostic-response-invalid"; }
    }
    const code = result && typeof result === "object" && result.ok === false
      ? String(result.error || "diagnostic-dispatch-failed") : "diagnostic-no-response";
    const known = new Set([
      "webview-unavailable", "untrusted-route", "injection-not-complete",
      "document-stale", "webview-stale", "runtime-dispatch-unavailable",
      "diagnostic-handler-no-response", "diagnostic-handler-failed",
      "diagnostic-dispatch-exception", "diagnostic-dispatch-failed",
      "diagnostic-bridge-timeout", "diagnostic-native-exception",
      "async-result-missing", "async-result-invalid", "async-javascript-error",
      "diagnostic-response-invalid", "diagnostic-no-response"
    ]);
    return known.has(code) ? code : "diagnostic-dispatch-failed";
  }

  async function queryAndroidPageDiagnosticsWithRetry() {
    const rawLight = await sendAndroidMainTabMessage({
      type: "DS_GET_PAGE_DIAGNOSTICS_LIGHT"
    });
    const light = normalizePageDiagnostics(rawLight);
    const lightweight = light?.ok === true && light.sampleKind === "lightweight-no-dom"
      ? {
          sampleKind: "lightweight-no-dom",
          sampleAt: Number(light.sampleAt || 0),
          runtimeReady: light.runtimeReady === true,
          paused: light.paused === true
        }
      : null;

    const releaseVersion = String(window.__spicyChatQolBundledVersion || "");
    const version = releaseVersion.match(/^(\d+)\.(\d+)\.(\d+)$/);
    const supportsLight = !!version &&
      (Number(version[1]) > 0 || Number(version[2]) > 2 ||
        (Number(version[2]) === 2 && Number(version[3]) >= 72));
    if (!lightweight && supportsLight) {
      return { full: null, lightweight: null,
        status: "light-probe-unreachable",
        error: androidDiagnosticFailure(rawLight) };
    }
    if (lightweight && !lightweight.runtimeReady) {
      return { full: null, lightweight, status: "runtime-initializing" };
    }

    const rawFull = await sendAndroidMainTabMessage({
      type: "DS_GET_PAGE_DIAGNOSTICS"
    });
    const full = normalizePageDiagnostics(rawFull);
    if (full?.ok === true && full.androidPartialDiagnostics !== true &&
        full.sampleKind !== "lightweight-no-dom") {
      return { full, lightweight, status: "full-runtime-snapshot" };
    }
    return {
      full: null, lightweight,
      status: lightweight ? "full-snapshot-unreachable" : "legacy-runtime-unreachable",
      error: androidDiagnosticFailure(rawFull)
    };
  }

  function partialAndroidPageDiagnostics(tab) {
    return {
      androidEnvironment: androidEnvironmentSnapshot(),
      runtimePerformance: {},
      performance: [],
      androidPartialDiagnostics: true,
      androidNativeBridge: true,
      url: String(tab?.url || "")
    };
  }

  const runtime = {
    id: "spicychat-qol-android",
    lastError: null,

    getManifest() {
      return {
        name: "SpicyChat QOL",
        version: String(window.__spicyChatQolBundledVersion || "0.0.0")
      };
    },

    getPlatformInfo(callback) {
      const info = androidPlatformInfo();
      if (callback) queueMicrotask(() => callback(info));
      return Promise.resolve(info);
    },

    getURL(path) {
      return String(path || "");
    },

    sendMessage(message, callback) {
      const promise = (async () => {
        if (message?.type === "DS_GET_DIAGNOSTIC_CONTEXT") {
          const tab = await queryAndroidMainTabWithRetry();

          if (!tab?.url) {
            // Keep the Android identity visible even when the main WebView is
            // between navigations. This also lets the baseline UI save a
            // clearly marked Options-only partial snapshot instead of failing
            // with "No performance baseline saved yet".
            return {
              ok: false,
              runtimeAvailable: false,
              url: "",
              title: "",
              pageDiagnostics: partialAndroidPageDiagnostics(null),
              androidNativeBridge: true,
              androidPartialDiagnostics: true
            };
          }

          const result = await queryAndroidPageDiagnosticsWithRetry();
          const liveDiagnostics = result?.full || null;
          const pageDiagnostics =
            liveDiagnostics || partialAndroidPageDiagnostics(tab);

          return {
            ok: true,
            // Neither a timeout nor a partial sample implies QoL is disabled.
            runtimeAvailable: !!liveDiagnostics,
            runtimeError: result?.error || "",
            runtimeProbeAvailable: !!result?.lightweight,
            runtimeStatus: result?.status || "snapshot-unavailable",
            runtimeProbeReady: result?.lightweight?.runtimeReady ?? null,
            runtimeProbePaused: result?.lightweight?.paused ?? null,
            androidDiagnosticMode: result?.status || "unavailable",
            url: tab.url || "",
            title: tab.title || "",
            pageDiagnostics,
            androidNativeBridge: true,
            androidPartialDiagnostics: !liveDiagnostics
          };
        }

        return await sendAndroidMainTabMessage(message);
      })().catch(() => null);

      if (callback) promise.then(callback);
      return promise;
    },

    onMessage: {
      addListener() {},
      removeListener() {},
      hasListener() { return false; }
    }
  };

  const tabs = {
    query(_queryInfo, callback) {
      const promise = queryAndroidMainTab().then(tab => tab ? [tab] : []);
      if (callback) promise.then(callback);
      return promise;
    },

    get(tabId, callback) {
      const promise = queryAndroidMainTab().then(tab => {
        if (!tab || Number(tabId) !== Number(tab.id)) return null;
        return tab;
      });
      if (callback) promise.then(callback);
      return promise;
    },

    sendMessage(tabId, message, callback) {
      const promise = queryAndroidMainTab().then(tab => {
        if (!tab || Number(tabId) !== Number(tab.id)) return null;
        return sendAndroidMainTabMessage(message);
      });
      if (callback) promise.then(callback);
      return promise;
    },

    __spicyChatQolAndroidUnsupported: true,
    __spicyChatQolAndroidSyntheticActiveTabOnly: true
  };

  window.chrome = {
    storage: {
      local: storageLocal,
      onChanged: storageOnChanged
    },

    permissions: {
      // Host permissions are an extension concept. Android's native bridge
      // remains restricted to the app/local options and trusted SpicyChat URLs.
      request(_permission, callback) {
        const promise = Promise.resolve(true);
        if (callback) promise.then(callback);
        return promise;
      }
    },

    runtime,
    tabs,

    downloads: {
      download(options, callback) {
        const promise = (async () => {
          const filename = String(options?.filename || "spicychat-qol-export.json");
          const url = String(options?.url || "");
          if (!url) throw new Error("Missing download URL");
          const response = await fetch(url);
          const blob = await response.blob();
          const bytes = new Uint8Array(await blob.arrayBuffer());
          const result = await call("saveFile", JSON.stringify({
            filename,
            fileName: filename,
            mimeType: blob.type || "application/octet-stream",
            base64: bytesToBase64(bytes)
          }));
          if (result?.canceled) throw new Error("Download canceled");
          if (result?.ok !== true || result?.verified !== true ||
              Number(result?.bytes) !== bytes.length) {
            throw new Error(result?.error || "Native download did not verify the saved bytes");
          }
          return 1;
        })();
        if (callback) {
          promise.then(id => callback(id)).catch(() => callback(undefined));
        }
        return promise;
      },
      onChanged: {
        addListener() {},
        removeListener() {},
        hasListener() { return false; }
      }
    }
  };


  // Browser-tab/session features cannot map 1:1 to the APK's lightweight
  // Android chat tabs. Keep saved desktop values intact, but make unsupported
  // controls visibly unavailable instead of letting them fail.
  const androidBrowserOnlySectionRules = [
    { re: /^Extension popup$/i, note: "The Android app uses its native QoL menu instead of the browser extension popup." },
    { re: /Inactive tab cleanup|Auto[- ]AFK/i, note: "Auto-AFK manages real browser tabs. Android uses one WebView plus lightweight chat-tab state." },
    { re: /Duplicate SpicyChat tab guard|Duplicate Tab Guard/i, note: "The browser duplicate-tab guard does not apply to Android's native chat tabs." },
    { re: /Tab cleanup|session analysis|Tab Session Library/i, note: "Browser tab/session analysis requires real browser tabs and background tab creation." }
  ];

  const androidBrowserOnlyFeatureRules = [
    /\bAuto[- ]AFK\b/i,
    /\bDuplicate tab guard\b/i,
    /\bDuplicate SpicyChat tab guard\b/i,
    /\bTab cleanup\b/i,
    /\bSession Analysis\b/i,
    /\bTab Session Library\b/i,
    /\bPer-tab QoL switch\b/i,
    /\bExtension popup\b/i
  ];

  const androidBrowserOnlyTextRules = [
    /Open selected in new window/i,
    /Collect open tabs/i,
    /Analyze\s*\/\s*enrich open bots/i,
    /Retry unresolved/i,
    /Save current session snapshot/i,
    /Check duplicate tabs now/i,
    /Run cleanup check now/i
  ];

  function androidText(node) {
    return String(node?.textContent || "").replace(/\s+/g, " ").trim();
  }

  function appendAndroidUnavailableNote(node, message) {
    if (!(node instanceof HTMLElement)) return;
    if (node.querySelector(":scope > .ds-android-browser-only-note")) return;
    const note = document.createElement("div");
    note.className = "ds-android-browser-only-note";
    note.textContent = message;
    note.style.cssText =
      "margin:8px 0 0;padding:8px 10px;border-radius:8px;" +
      "background:rgba(123,97,255,.11);color:#c7baff;font-size:11px;" +
      "line-height:1.4;";
    node.appendChild(note);
  }

  function disableAndroidBrowserOnlySection(section, message) {
    if (!(section instanceof HTMLElement)) return;
    if (section.dataset.dsAndroidBrowserOnly === "1") return;
    section.dataset.dsAndroidBrowserOnly = "1";
    section.style.opacity = "0.62";
    section.querySelectorAll("input, select, textarea, button").forEach(control => {
      if (control.matches(".settings-card-toggle, .settings-card-pin, .settings-card-reset")) return;
      control.disabled = true;
      control.setAttribute("aria-disabled", "true");
    });
    appendAndroidUnavailableNote(section.querySelector(".settings-card-body") || section, message);
  }

  function markAndroidBrowserOnlySections(root = document) {
    const pages = [];
    if (root.matches?.('[data-page="browser"]')) pages.push(root);
    root.querySelectorAll?.('[data-page="browser"]')?.forEach(page => pages.push(page));
    if (root === document) document.querySelectorAll('[data-page="browser"]').forEach(page => pages.push(page));

    for (const page of [...new Set(pages)]) {
      page.querySelectorAll("section.card").forEach(section => {
        const heading = androidText(section.querySelector("h2"));
        const rule = androidBrowserOnlySectionRules.find(item => item.re.test(heading));
        if (rule) disableAndroidBrowserOnlySection(section, rule.note);
      });
    }

    root.querySelectorAll?.("button, input, select")?.forEach(control => {
      if (!(control instanceof HTMLElement)) return;
      const text = androidText(control);
      if (!androidBrowserOnlyTextRules.some(re => re.test(text))) return;
      control.disabled = true;
      control.setAttribute("aria-disabled", "true");
      control.style.opacity = "0.58";
      control.title = "Unavailable in the Android app because it requires real browser tabs.";
    });
  }

  function markAndroidFeatureCatalog(root = document) {
    root.querySelectorAll?.(".feature-index-item, .feature-catalog-item")?.forEach(item => {
      if (!(item instanceof HTMLElement)) return;
      const title = androidText(item.querySelector(".feature-index-title") || item.querySelector("strong") || item);
      if (!androidBrowserOnlyFeatureRules.some(re => re.test(title))) return;
      if (item.dataset.dsAndroidBrowserOnly === "1") return;
      item.dataset.dsAndroidBrowserOnly = "1";
      item.style.opacity = "0.65";
      const button = item.querySelector("button");
      if (button) {
        button.disabled = true;
        button.textContent = "Unavailable on Android";
      }
      const badges = item.querySelector(".feature-index-badges") || item.querySelector(".feature-index-main");
      if (badges && !item.querySelector(".ds-android-feature-badge")) {
        const badge = document.createElement("span");
        badge.className = "feature-badge ds-android-feature-badge";
        badge.textContent = "Android: browser-only";
        badges.appendChild(badge);
      }
    });
  }

  function markAndroidSettingsSearchResults(root = document) {
    root.querySelectorAll?.(".settings-search-result")?.forEach(result => {
      if (!(result instanceof HTMLElement)) return;
      const text = androidText(result);
      if (!androidBrowserOnlyFeatureRules.some(re => re.test(text)) &&
          !androidBrowserOnlyTextRules.some(re => re.test(text))) return;
      result.hidden = true;
      result.dataset.dsAndroidBrowserOnly = "1";
    });
  }

  function updateAndroidEnvironmentCopy(root = document) {
    const status = root.querySelector?.("#androidEnvironmentStatus");
    if (status) {
      status.textContent =
        "Dedicated SpicyChat QoL Android app detected. Mobile / Compact settings use the Android-safe WebView path.";
    }
  }

  function installAndroidCommandPaletteHandoff(root = document) {
    const button = root.querySelector?.("#openCommandPaletteFromOptions");
    if (!button || button.dataset.dsAndroidMainAction === "1") return;
    button.dataset.dsAndroidMainAction = "1";
    button.title = "Close Settings and open the palette in the main SpicyChat view";
    button.addEventListener("click", event => {
      event.preventDefault();
      event.stopPropagation();
      event.stopImmediatePropagation();
      const status = document.querySelector("#commandPaletteStatus");
      if (status) status.textContent = "Opening Command Palette in SpicyChat…";
      call("optionsOpenMainAction", "commandPalette").catch(error => {
        console.warn("[DS Options Bridge] Could not open Command Palette", error);
        if (status) status.textContent = "Could not hand the Command Palette back to the Android app.";
      });
    }, true);
  }

  function applyAndroidOptionsCompatibility(root = document) {
    markAndroidBrowserOnlySections(root);
    markAndroidFeatureCatalog(root);
    markAndroidSettingsSearchResults(root);
    updateAndroidEnvironmentCopy(root);
    installAndroidCommandPaletteHandoff(root);
  }

  function installAndroidOptionsCompatibility() {
    applyAndroidOptionsCompatibility(document);
    const observer = new MutationObserver(records => {
      let needsFullPass = false;
      for (const record of records) {
        for (const node of record.addedNodes || []) {
          if (!(node instanceof Element)) continue;
          applyAndroidOptionsCompatibility(node);
          needsFullPass = true;
        }
      }
      if (needsFullPass) {
        markAndroidSettingsSearchResults(document);
        markAndroidFeatureCatalog(document);
        installAndroidCommandPaletteHandoff(document);
      }
    });
    observer.observe(document.documentElement, { childList: true, subtree: true });

    document.addEventListener("input", event => {
      if (event.target?.id === "settingsSearch") {
        queueMicrotask(() => markAndroidSettingsSearchResults(document));
        setTimeout(() => markAndroidSettingsSearchResults(document), 0);
      }
    }, true);

    document.addEventListener("click", () => {
      setTimeout(() => applyAndroidOptionsCompatibility(document), 0);
      setTimeout(() => applyAndroidOptionsCompatibility(document), 80);
    }, true);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", installAndroidOptionsCompatibility, { once: true });
  } else {
    installAndroidOptionsCompatibility();
  }

  function bytesToBase64(bytes) {
    let binary = "";
    const chunkSize = 0x8000;
    for (let i = 0; i < bytes.length; i += chunkSize) {
      binary += String.fromCharCode(...bytes.subarray(i, i + chunkSize));
    }
    return btoa(binary);
  }

  window._dsSaveFile = function (content, filename, mimeType) {
    return call("saveFile", JSON.stringify({
      text: String(content ?? ""),
      content: String(content ?? ""),
      filename: String(filename || "spicychat-qol-export.txt"),
      fileName: String(filename || "spicychat-qol-export.txt"),
      mimeType: String(mimeType || "text/plain;charset=utf-8")
    }));
  };


  function acceptToExtensions(accept) {
    return String(accept || "")
      .split(",")
      .map(part => part.trim().toLowerCase())
      .filter(part => /^\.[a-z0-9]{1,12}$/.test(part))
      .map(part => part.slice(1));
  }

  function base64ToBytes(base64) {
    const binary = atob(String(base64 || ""));
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  }

  // Local file:// Options pages do not get a reliable Android file chooser on
  // every WebView build. Route explicit file inputs through Flutter's picker.
  document.addEventListener("click", event => {
    const input = event.target?.closest?.('input[type="file"]');
    if (!input || input.dataset.dsAndroidNativePickerBusy === "1") return;

    event.preventDefault();
    event.stopPropagation();
    input.dataset.dsAndroidNativePickerBusy = "1";

    call("pickFiles", JSON.stringify({
      allowedExtensions: acceptToExtensions(input.accept)
    })).then(result => {
      if (!result?.base64) return;
      const bytes = base64ToBytes(result.base64);
      const name = String(result.name || result.fileName || "backup.json");
      const file = new File([bytes], name, { type: "application/octet-stream" });
      const transfer = new DataTransfer();
      transfer.items.add(file);
      input.files = transfer.files;
      input.dispatchEvent(new Event("change", { bubbles: true }));
    }).catch(error => {
      console.warn("[DS Options Bridge] Native file picker failed", error);
    }).finally(() => {
      delete input.dataset.dsAndroidNativePickerBusy;
    });
  }, true);

  // Generic generated-download bridge for Android Options.
  // Handles detached/programmatic <a download>.click() in addition to normal
  // attached link clicks.
  const _androidGeneratedBlobs = new Map();
  const _optionsOriginalCreateObjectURL =
    typeof URL.createObjectURL === "function"
      ? URL.createObjectURL.bind(URL)
      : null;
  const _optionsOriginalRevokeObjectURL =
    typeof URL.revokeObjectURL === "function"
      ? URL.revokeObjectURL.bind(URL)
      : null;
  const _optionsOriginalAnchorClick = HTMLAnchorElement.prototype.click;

  function isAndroidGeneratedHref(href) {
    const value = String(href || "");
    return value.startsWith("blob:") || value.startsWith("data:");
  }

  function androidGeneratedFilename(link) {
    const requested = String(link?.download || "").trim();
    if (requested) return requested;
    return "spicychat-qol-export.txt";
  }

  async function saveAndroidGeneratedBlob(blob, filename) {
    const bytes = new Uint8Array(await blob.arrayBuffer());
    const result = await call("saveFile", JSON.stringify({
      filename,
      fileName: filename,
      mimeType: blob.type || "application/octet-stream",
      base64: bytesToBase64(bytes)
    }));
    if (result?.ok !== true || result?.verified !== true ||
        Number(result?.bytes) !== bytes.length) {
      throw new Error(result?.canceled ? "Download canceled" :
        result?.error || "Native download was not verified");
    }
    return result;
  }

  async function saveAndroidGeneratedHref(href, filename) {
    const value = String(href || "");
    let blob = _androidGeneratedBlobs.get(value) || null;

    if (!blob) {
      const response = await fetch(value);
      blob = await response.blob();
    }

    return saveAndroidGeneratedBlob(blob, filename);
  }

  function routeOptionsGeneratedAnchor(link, source = "anchor") {
    if (!(link instanceof HTMLAnchorElement)) return false;

    const href = String(link.href || "");
    if (!link.hasAttribute("download") || !isAndroidGeneratedHref(href)) {
      return false;
    }

    if (link.dataset.dsAndroidNativeDownloadBusy === "1") {
      return true;
    }

    link.dataset.dsAndroidNativeDownloadBusy = "1";
    const filename = androidGeneratedFilename(link);

    saveAndroidGeneratedHref(href, filename)
      .then(result => {
        if (!result?.canceled) {
          console.log(
            `[DS Options Bridge] Native generated download saved (${source}): ${filename}`
          );
        }
      })
      .catch(error => {
        console.warn(
          `[DS Options Bridge] Native generated download failed (${source})`,
          error
        );
      })
      .finally(() => {
        delete link.dataset.dsAndroidNativeDownloadBusy;
      });

    return true;
  }

  if (_optionsOriginalCreateObjectURL) {
    URL.createObjectURL = function dsAndroidOptionsCreateObjectURL(object) {
      const url = _optionsOriginalCreateObjectURL(object);
      if (object instanceof Blob) {
        _androidGeneratedBlobs.set(url, object);
      }
      return url;
    };
  }

  if (_optionsOriginalRevokeObjectURL) {
    URL.revokeObjectURL = function dsAndroidOptionsRevokeObjectURL(url) {
      const value = String(url || "");
      const result = _optionsOriginalRevokeObjectURL(value);
      setTimeout(() => _androidGeneratedBlobs.delete(value), 0);
      return result;
    };
  }

  HTMLAnchorElement.prototype.click = function dsAndroidOptionsAnchorClick() {
    if (routeOptionsGeneratedAnchor(this, "programmatic-click")) {
      return;
    }
    return _optionsOriginalAnchorClick.call(this);
  };

  document.addEventListener("click", event => {
    const target =
      event.target instanceof Element
        ? event.target
        : event.target?.parentElement;
    const link = target?.closest?.("a[download]");
    if (!link) return;

    if (!routeOptionsGeneratedAnchor(link, "document-click")) return;

    event.preventDefault();
    event.stopPropagation();
    event.stopImmediatePropagation();
  }, true);

  window._dsSaveGeneratedDownload = async function (
    source,
    filename = "spicychat-qol-export.txt",
    mimeType = "application/octet-stream"
  ) {
    if (source instanceof Blob) {
      return saveAndroidGeneratedBlob(source, String(filename));
    }

    if (source instanceof ArrayBuffer) {
      return saveAndroidGeneratedBlob(
        new Blob([source], { type: String(mimeType) }),
        String(filename)
      );
    }

    if (ArrayBuffer.isView(source)) {
      return saveAndroidGeneratedBlob(
        new Blob(
          [source.buffer.slice(
            source.byteOffset,
            source.byteOffset + source.byteLength
          )],
          { type: String(mimeType) }
        ),
        String(filename)
      );
    }

    const value = String(source || "");
    if (isAndroidGeneratedHref(value)) {
      return saveAndroidGeneratedHref(value, String(filename));
    }

    return saveAndroidGeneratedBlob(
      new Blob([value], { type: String(mimeType) }),
      String(filename)
    );
  };

  document.addEventListener("click", event => {
    const link = event.target.closest?.("a[href]");
    if (!link) return;

    let url;
    try { url = new URL(link.href, location.href); }
    catch { return; }

    if (url.protocol !== "http:" && url.protocol !== "https:") return;

    event.preventDefault();
    event.stopPropagation();
    call("optionsOpenExternal", url.href).catch(() => {});
  }, true);
})();

// === DS QOL ANDROID ACCOUNT SYNC HOTFIX BEGIN ===
"use strict";

(() => {
  if (window.__dsQolAndroidSyncServiceInstalled) return;
  window.__dsQolAndroidSyncServiceInstalled = true;
  const IS_ANDROID_OPTIONS = !!window.__spicyChatQolOptionsBridgeInstalled;
  const ANDROID_SYNC_BUILD = "0.2.47-android-parity-1";
  const API_BASE = "https://syncqol.drache.uk";
  const STATE_KEY = "qolSyncStateV1";
  const AUTH_KEY = "qolSyncAuthV1";
  const DEVICE_PREFS_KEY = "qolSyncDevicePrefsV1";
  const GRANULAR_PREFIX = "dsSettingV1:";
  const INDEX_KEY = "dsSettingsIndexV1";
  const MIGRATION_KEY = "dsGranularSettingsV1";
  const REVISION_KEY = "dsSettingsRevisionV1";
  const ALARM_NAME = "ds-qol-account-sync-v1";
  // DS_ANDROID_QOL_030_SYNC_INTERVAL_V1: match shared QoL device preferences.
  const DEFAULT_SYNC_INTERVAL_MINUTES = 720;
  const VALID_SYNC_INTERVAL_MINUTES = new Set([0, 30, 60, 180, 360, 720, 1440]);
  const AUTO_SYNC_QUIET_MS = 15 * 60_000;
  const AUTO_SYNC_FALLBACK_MS = 180 * 60_000;
  const REQUEST_TIMEOUT_MS = 30000;
  const MAX_PUSH_KEYS = 20;
  const LIST_LEDGER_KEY = "qolSyncListLedgerV1";
  const LIST_DATA_PREFIX = "qolDataV1_";
  const LIST_SHARDS = 32;
  const LIST_SOURCES = Object.freeze({
    blockedBots: { storage: "blockedBots", kind: "object" },
    favoriteBots: { storage: "favoriteBots", kind: "object" },
    laterBots: { storage: "laterBots", kind: "object" },
    notInterestedBots: { storage: "notInterestedBots", kind: "object" },
    openedChats: { storage: "openedChats", kind: "array" }
  });
  const LIST_NAMES = Object.keys(LIST_SOURCES);
  const VALID_LIST_MODES = new Set(["off", "two-way", "upload-only", "download-only"]);
  const pendingListSources = new Set();
  let listSyncTimer = null;
  const expectedListWrites = new Map();


  let pendingLocalPatch = new Map();
  let pendingLocalDeleted = new Set();
  let pushTimer = null;
  let syncChain = Promise.resolve();
  const remoteExpectedWrites = new Map();

  function now() {
    return Date.now();
  }

  function randomUuid() {
    try {
      return crypto.randomUUID();
    } catch {
      const bytes = new Uint8Array(16);
      crypto.getRandomValues(bytes);
      bytes[6] = (bytes[6] & 0x0f) | 0x40;
      bytes[8] = (bytes[8] & 0x3f) | 0x80;
      const hex = [...bytes].map(v => v.toString(16).padStart(2, "0")).join("");
      return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
    }
  }

  function normalizeState(value) {
    const source = value && typeof value === "object" && !Array.isArray(value) ? value : {};
    return {
      schemaVersion: 1,
      deviceId: String(source.deviceId || "").trim(),
      deviceCreatedAt: Math.max(0, Number(source.deviceCreatedAt || 0)),
      accountId: String(source.accountId || "").trim(),
      linkedAt: Math.max(0, Number(source.linkedAt || 0)),
      automatic: source.automatic !== false,
      paused: source.paused === true,
      lastRevision: Math.max(0, Number(source.lastRevision || 0)),
      lastListRevision: Math.max(0, Number(source.lastListRevision || 0)),
      lastSyncAt: Math.max(0, Number(source.lastSyncAt || 0)),
      lastSyncAttemptAt: Math.max(0, Number(source.lastSyncAttemptAt || 0)),
      lastLocalStorageRevision: Math.max(0, Number(source.lastLocalStorageRevision || 0)),
      lastError: String(source.lastError || "").slice(0, 500),
      lastErrorAt: Math.max(0, Number(source.lastErrorAt || 0)),
      lastStatus: String(source.lastStatus || "").slice(0, 80)
    };
  }

  function normalizeAuth(value) {
    const source = value && typeof value === "object" && !Array.isArray(value) ? value : {};
    return {
      token: String(source.token || "").trim()
    };
  }

  const VALID_SYNC_MODES = new Set(["off", "two-way", "upload-only", "download-only", "manual"]);
  const MERGEABLE_SET_KEYS = new Set([
    "blockedWords", "blockedTags", "blockedCreators", "blockedBotIds", "blockedBotNames",
    "includeTags", "excludeTags", "notInterestedBotIds", "notInterestedBotNames"
  ]);

  function normalizeDevicePrefs(value, fallbackMode = "two-way") {
    const source = value && typeof value === "object" && !Array.isArray(value) ? value : {};
    const requestedMode = String(source.mode || fallbackMode || "two-way");
    const allowedKeys = Array.isArray(source.allowedKeys)
      ? [...new Set(source.allowedKeys.map(key => String(key || "").trim()).filter(Boolean))].sort()
      : null;
    const listModes = {};
    for (const name of LIST_NAMES) {
      const mode = String(source.listModes?.[name] || "off");
      listModes[name] = VALID_LIST_MODES.has(mode) ? mode : "off";
    }
    return {
      schemaVersion: 2,
      mode: VALID_SYNC_MODES.has(requestedMode) ? requestedMode : "two-way",
      syncIntervalMinutes: source.syncIntervalMinutes != null && VALID_SYNC_INTERVAL_MINUTES.has(Number(source.syncIntervalMinutes))
        ? Number(source.syncIntervalMinutes) : DEFAULT_SYNC_INTERVAL_MINUTES,
      allowedKeys,
      listModes,
      listUploadDelayMinutes: Object.fromEntries(LIST_NAMES.map(name=>[name,androidListDelay(source,name)])),
      scopes: Array.isArray(source.scopes) ? [...new Set(source.scopes.map(scope => String(scope || "").trim()).filter(Boolean))] : [],
      fullDownloadNeeded: source.fullDownloadNeeded === true,
      fullUploadNeeded: source.fullUploadNeeded === true
    };
  }

  function allowedKeySet(prefs) {
    return Array.isArray(prefs?.allowedKeys) ? new Set(prefs.allowedKeys) : null;
  }

  function keyAllowed(prefs, key) {
    if (parseListDataKey(key)) return true; // The list direction is checked separately.
    // The saved-list journal, not ordinary settings sync, owns these mirrors.
    if (key === "blockedBotIds" || key === "blockedBotNames") return false;
    const allowed = allowedKeySet(prefs);
    return !allowed || allowed.has(String(key || ""));
  }

  function filterChangesForDevice(changes, deletedKeys, prefs) {
    const filteredChanges = {};
    for (const [key, value] of Object.entries(changes || {})) {
      if (keyAllowed(prefs, key)) filteredChanges[key] = value;
    }
    const filteredDeleted = [...new Set((deletedKeys || []).map(key => String(key || "").trim()).filter(Boolean))]
      .filter(key => keyAllowed(prefs, key) && !Object.prototype.hasOwnProperty.call(filteredChanges, key));
    return { changes: filteredChanges, deletedKeys: filteredDeleted };
  }

  function canAutoUpload(prefs) {
    return prefs?.mode === "two-way" || prefs?.mode === "upload-only";
  }
  function listMayUpload(prefs, name) {
    return ["two-way", "upload-only"].includes(prefs?.listModes?.[name]);
  }
  function listMayDownload(prefs, name) {
    return ["two-way", "download-only"].includes(prefs?.listModes?.[name]);
  }
  function anyListsActive(prefs) {
    return LIST_NAMES.some(name => prefs?.listModes?.[name] !== "off");
  }
  function parseListDataKey(key) {
    const m = /^qolDataV1_(blockedBots|favoriteBots|laterBots|notInterestedBots|openedChats)_([a-f0-9]{32})_(\d{2})$/.exec(String(key || ""));
    return m && Number(m[3]) < LIST_SHARDS ? { scope: m[1], device: m[2], shard: Number(m[3]) } : null;
  }
  function listShard(id) {
    // UUIDv7s share long leading timestamp prefixes. Hash the entire ID,
    // otherwise thousands of bots could land in one oversized cloud record.
    let h = 2166136261;
    for (const c of String(id || "").toLowerCase()) {
      h = Math.imul(h ^ c.charCodeAt(0), 16777619);
    }
    return (h >>> 0) % LIST_SHARDS;
  }
  function listDataKey(scope, deviceId, shard) {
    return `${LIST_DATA_PREFIX}${scope}_${deviceId.replace(/-/g, "").toLowerCase()}_${String(shard).padStart(2, "0")}`;
  }
  function listIds(value, scope) {
    const source = scope === "openedChats" ? value : value?.ids;
    const ids = (Array.isArray(source) ? source : [])
      .map(id => String(id || "").trim().toLowerCase())
      .filter(id => /^[0-9a-f-]{20,80}$/.test(id));
    // The blocked list supports manual name patterns as well as bot IDs.
    // Keep them as separate, recognizable members of the compact ID journal.
    if (scope === "blockedBots" && Array.isArray(value?.names)) {
      ids.push(...value.names.map(name => `name:${String(name || "").trim().toLowerCase()}`)
        .filter(name => /^name:.{1,120}$/.test(name) && !/[\x00-\x1f]/.test(name)));
    }
    return [...new Set(ids)].sort();
  }
  function validListMember(value) {
    return typeof value === "string" && (/^[0-9a-f-]{20,80}$/.test(value) || /^name:[^\x00-\x1f]{1,120}$/.test(value));
  }
  function normalizeListLedger(value) {
    const src = value && typeof value === "object" ? value : {};
    return { version: 1, local: src.local || {}, cloud: src.cloud || {}, lastIds: src.lastIds || {}, dirty: src.dirty || {} };
  }
  function chooseListOp(a, b) {
    if (!a) return b;
    if (!b) return a;
    const ta = Number(a[0] || 0), tb = Number(b[0] || 0);
    if (ta !== tb) return tb > ta ? b : a;
    // If clocks tie, prefer a block over removing one (safer than dropping it).
    return Number(b[1] || 0) > Number(a[1] || 0) ? b : a;
  }
  // DS_ANDROID_0317_LIST_INTEGRITY: a successful missing key is different
  // from a denied, cancelled, malformed or unavailable storage response.
  const cloudObject = value => !!value && typeof value === "object" && !Array.isArray(value);
  function requireCloudRead(value, error) {
    if (error || !cloudObject(value) || value.ok === false || value.__dsAndroidStorageError === true) {
      throw Error("Cloud storage read unavailable; local data retained");
    }
    return value;
  }
  function requireListShape(scope, value, allowMissing=false) {
    if (value === undefined && allowMissing) return;
    if (scope === "openedChats" ? !Array.isArray(value) :
        !cloudObject(value) || !Array.isArray(value.ids) ||
        (scope === "blockedBots" && value.names !== undefined && !Array.isArray(value.names))) {
      throw Error(`Invalid ${scope} list projection; local data retained`);
    }
    const ids = scope === "openedChats" ? value : value.ids;
    if (ids.some(id=>typeof id!=="string" || !/^[0-9a-f-]{20,80}$/i.test(id.trim()))) throw Error(`Invalid ${scope} member; local data retained`);
    if (scope === "blockedBots" && (value.names||[]).some(name=>typeof name!=="string" || !name.trim() || name.trim().length>120 || /[\x00-\x1f]/.test(name))) throw Error("Invalid blocked name; local data retained");
  }
  function validJournalOp(op) {
    return Array.isArray(op) && Number.isFinite(Number(op[0])) && Number(op[0]) > 0 && (op[1] === 0 || op[1] === 1);
  }
  function requireAccountedList(scope, oldIds, best) {
    const unaccounted = oldIds.filter(id => !Object.hasOwn(best,id) || !validJournalOp(best[id]));
    if (unaccounted.length) throw Error(`Cloud sync retained ${scope}: ${unaccounted.length} local members have no valid journal operation`);
    const removed = oldIds.filter(id => best[id][1] === 0);
    requireSafeRemovalBatch(scope, oldIds.length, removed.length);
  }
  // Existing journals may already contain accidental tombstones from an older
  // client. Quarantine suspicious batches even when operations are well formed.
  function requireSafeRemovalBatch(scope, before, removed) {
    if (removed >= 25 && (removed >= 100 || removed * 5 >= before)) {
      throw Error(`Cloud sync quarantined ${scope}: ${removed} removals require explicit reconciliation`);
    }
  }
  const cloudLedgerBaselines = new WeakMap();
  async function compareCloudStorage(expected, payload) {
    if (!await window.__dsAndroidCloudCompareSet(expected,payload)) throw Error("Cloud list or ledger changed; retry from authoritative storage");
  }
  async function readListLedger() {
    const r = await storageGet([LIST_LEDGER_KEY]);
    const raw = r[LIST_LEDGER_KEY];
    if (raw !== undefined && (!cloudObject(raw) || raw.version !== 1 ||
        ['local','cloud','lastIds','dirty'].some(key => !cloudObject(raw[key])))) {
      throw Error("Invalid Cloud Sync ledger; local data retained");
    }
    const ledger = normalizeListLedger(raw);
    cloudLedgerBaselines.set(ledger, JSON.stringify(raw ?? null));
    return ledger;
  }
  async function writeListLedger(ledger) {
    const baseline = cloudLedgerBaselines.get(ledger);
    if (baseline === undefined) throw Error("Unverified Cloud Sync ledger");
    const next = JSON.stringify(ledger);
    if (baseline === next) return;
    await compareCloudStorage({[LIST_LEDGER_KEY]:JSON.parse(baseline)}, {[LIST_LEDGER_KEY]:ledger});
    cloudLedgerBaselines.set(ledger,next);
  }


  function canAutoDownload(prefs) {
    return prefs?.mode === "two-way" || prefs?.mode === "download-only";
  }

  function sameAllowedKeys(a, b) {
    const left = Array.isArray(a) ? [...a].sort() : null;
    const right = Array.isArray(b) ? [...b].sort() : null;
    return JSON.stringify(left) === JSON.stringify(right);
  }

  function storageGet(keys) {
    return new Promise((resolve,reject) => {
      try {
        chrome.storage.local.get(keys, result => {
          try { resolve(requireCloudRead(result, chrome.runtime.lastError)); }
          catch (error) { reject(error); }
        });
      } catch (error) { reject(error); }
    });
  }

  function storageSet(value) {
    return new Promise(resolve => {
      try {
        chrome.storage.local.set(value, () => resolve(!chrome.runtime.lastError));
      } catch {
        resolve(false);
      }
    });
  }

  function storageRemove(keys) {
    return new Promise(resolve => {
      try {
        chrome.storage.local.remove(keys, () => resolve(!chrome.runtime.lastError));
      } catch {
        resolve(false);
      }
    });
  }

  async function getStateAndAuth() {
    const data = await storageGet([STATE_KEY, AUTH_KEY]);
    const state = normalizeState(data[STATE_KEY]);
    const auth = normalizeAuth(data[AUTH_KEY]);
    if (!state.deviceId) {
      state.deviceId = randomUuid();
      state.deviceCreatedAt = now();
      await storageSet({ [STATE_KEY]: state });
    }
    return { state, auth };
  }

  async function getSyncContext() {
    const data = await storageGet([STATE_KEY, AUTH_KEY, DEVICE_PREFS_KEY]);
    const state = normalizeState(data[STATE_KEY]);
    const auth = normalizeAuth(data[AUTH_KEY]);
    const prefs = normalizeDevicePrefs(data[DEVICE_PREFS_KEY]);
    if (!state.deviceId) {
      state.deviceId = randomUuid();
      state.deviceCreatedAt = now();
      await storageSet({ [STATE_KEY]: state });
    }
    return { state, auth, prefs };
  }

  async function saveDevicePrefs(value) {
    const next = normalizeDevicePrefs(value);
    await storageSet({ [DEVICE_PREFS_KEY]: next });
    return next;
  }

  async function saveStatePatch(patch) {
    const current = await storageGet([STATE_KEY]);
    const next = { ...normalizeState(current[STATE_KEY]), ...(patch || {}) };
    if (!await storageSet({ [STATE_KEY]: next })) throw Error("Could not save cloud sync state");
    return next;
  }

  function safeErrorMessage(error) {
    if (!error) return "Unknown sync error";
    if (typeof error === "string") return error.slice(0, 500);
    return String(error.message || error.error || error.statusText || error).slice(0, 500);
  }

  // DS_ANDROID_0316_CLOUD_GUARD: shared, persistent server backoff.
  const CLOUD_BACKOFF_KEY = "qolSyncBackoffV1";
  async function readCloudBackoff() {
    return new Promise((resolve, reject) => {
      try { chrome.storage.local.get([CLOUD_BACKOFF_KEY], result => {
        if (chrome.runtime.lastError) reject(new Error("Cloud backoff storage unavailable"));
        else resolve(result?.[CLOUD_BACKOFF_KEY] || {});
      }); } catch (error) { reject(error); }
    });
  }
  function cloudBackoffFor(response, payload, previous, at) {
    const detail = `${payload?.error || ""} ${payload?.message || ""}`;
    const quota = /(?:D1|rows? read|rows? writ)[\s\S]{0,120}(?:daily|per day)|(?:daily|per day)[\s\S]{0,120}(?:D1|rows? read|rows? writ)/i.test(detail) && /(?:limit|quota|exceed)/i.test(detail);
    if (!quota && response.status !== 429 && response.status < 500) return null;
    const failures = Math.min(8, Math.max(0, Number(previous.failures) || 0) + 1);
    const raw = response.headers?.get?.("Retry-After");
    const retryAt = raw && /^\d+$/.test(raw) ? at + Number(raw)*1000 : Date.parse(raw || "") || 0;
    const nextDay = (Math.floor(at / 86400000) + 1) * 86400000;
    return {until:Math.max(Number(previous.until)||0, retryAt, quota ? nextDay + 60000 : at + Math.min(3600000, 60000 * 2 ** failures)), failures, reason:quota?'daily-quota':'service-backoff'};
  }
  let volatileCloudBackoff = {};
  async function getCloudBackoff() {
    const saved = await readCloudBackoff();
    return Number(volatileCloudBackoff.until||0)>Number(saved.until||0)?volatileCloudBackoff:saved;
  }
  async function rememberCloudBackoff(response,payload) {
    const before=await getCloudBackoff();
    const next=cloudBackoffFor(response,payload,before,Date.now());
    if(!next)return;
    volatileCloudBackoff=next;
    if(!await storageSet({[CLOUD_BACKOFF_KEY]:next})) throw Error("Cloud service limited; backoff could not be saved");
  }
  async function api(path, { method = "GET", token = "", body = null, timeoutMs = REQUEST_TIMEOUT_MS } = {}) {
    const backoff=await getCloudBackoff();
    if(Number(backoff.until||0)>Date.now()){
      const error=new Error(`Cloud sync temporarily waiting until ${new Date(backoff.until).toISOString()}. Local changes are retained.`);
      error.code="cloud_backoff";throw error;
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), Math.max(1000, Number(timeoutMs) || REQUEST_TIMEOUT_MS));
    try {
      const headers = { Accept: "application/json" };
      if (body !== null) headers["Content-Type"] = "application/json";
      if (token) headers.Authorization = `Bearer ${token}`;
      const response = await fetch(`${API_BASE}${path}`, {
        method,
        headers,
        body: body === null ? undefined : JSON.stringify(body),
        cache: "no-store",
        signal: controller.signal
      });
      let payload = null;
      try { payload = await response.json(); }
      catch { payload = null; }
      if (!response.ok) {
        await rememberCloudBackoff(response,payload);
        const err = new Error(payload?.message || `Sync API returned HTTP ${response.status}`);
        err.code = payload?.error || `http_${response.status}`;
        err.status = response.status;
        err.payload = payload;
        throw err;
      }
      if (/^\/v1\/sync(?:\?|$)/.test(path) && (!payload || payload.revision == null || !Number.isSafeInteger(Number(payload.revision)) || Number(payload.revision)<0)) throw Error("Unverified cloud sync revision");
      // Never clear a newer backoff set by the other WebView. An expired
      // entry is harmless; reset only this process's failure memory.
      if(Number(volatileCloudBackoff.until||0)<=Date.now())volatileCloudBackoff={};
      return payload || { ok: true };
    } finally {
      clearTimeout(timer);
    }
  }

  function equalValue(a, b) {
    if (Object.is(a, b)) return true;
    if (a == null || b == null || typeof a !== "object" || typeof b !== "object") return false;
    try { return JSON.stringify(a) === JSON.stringify(b); }
    catch { return false; }
  }

  async function currentLocalSettings(prefs = null) {
    const first = await storageGet([INDEX_KEY, REVISION_KEY]);
    const index = [...new Set((Array.isArray(first[INDEX_KEY]) ? first[INDEX_KEY] : [])
      .map(name => String(name || "").trim())
      .filter(Boolean))].sort();
    if (!index.length) return { settings: {}, index: [], localRevision: Number(first[REVISION_KEY] || 0) || 0 };
    const keys = index.filter(name => !prefs || keyAllowed(prefs, name)).map(name => `${GRANULAR_PREFIX}${name}`);
    const values = await storageGet(keys);
    const settings = {};
    for (const name of index) {
      const key = `${GRANULAR_PREFIX}${name}`;
      if (Object.prototype.hasOwnProperty.call(values, key) && (!prefs || keyAllowed(prefs, name))) settings[name] = values[key];
    }
    return { settings, index, localRevision: Number(first[REVISION_KEY] || 0) || 0 };
  }

  // Android sync is owned by the live WebView; there is no Chrome alarm.
  async function ensureSyncAlarm() { return true; }

  function queued(task) {
    const run = syncChain.then(task, task);
    syncChain = run.catch(() => {});
    return run;
  }

  async function recordFailure(error, status = "Error") {
    const message = safeErrorMessage(error);
    await saveStatePatch({
      lastSyncAttemptAt: now(),
      lastError: message,
      lastErrorAt: now(),
      lastStatus: status
    });
    return { ok: false, error: error?.code || "sync_error", message };
  }

  async function pushPatch(changes, deletedKeys = [], options = {}) {
    const { state, auth, prefs } = await getSyncContext();
    if (!state.accountId || !auth.token) return { ok: false, skipped: true, reason: "not-linked" };
    if (!options.force && (state.paused || state.automatic === false || !canAutoUpload(prefs))) {
      return { ok: false, skipped: true, reason: "upload-disabled-on-this-device" };
    }

    const filtered = filterChangesForDevice(changes, deletedKeys, prefs);
    const changeEntries = Object.entries(filtered.changes);
    const cleanDeleted = filtered.deletedKeys;
    if (!changeEntries.length && !cleanDeleted.length) return { ok: true, applied: 0, filtered: true };

    const payloadChanges = Object.fromEntries(changeEntries);
    try {
      const result = await api("/v1/sync", {
        method: "POST",
        token: auth.token,
        body: {
          changes: payloadChanges,
          deletedKeys: cleanDeleted,
          baseRevision: options.baseRevision == null ? state.lastRevision : Number(options.baseRevision || 0)
        }
      });
      const appliedCount = Number(result.applied || changeEntries.length + cleanDeleted.length);
      const patch = {
        lastSyncAt: now(),
        lastSyncAttemptAt: now(),
        lastError: "",
        lastErrorAt: 0,
        lastStatus: `Uploaded ${appliedCount} setting${appliedCount === 1 ? "" : "s"}`
      };
      if (options.localRevision) patch.lastLocalStorageRevision = Math.max(state.lastLocalStorageRevision, Number(options.localRevision || 0));
      await saveStatePatch(patch);
      return { ok: true, ...result };
    } catch (error) {
      if (error?.status === 409 && error?.code === "sync_conflict") {
        await saveStatePatch({
          lastSyncAttemptAt: now(),
          lastError: "Settings changed on another device. Resolving the cloud revision before retrying.",
          lastErrorAt: now(),
          lastStatus: "Conflict"
        });
        return { ok: false, conflict: true, revision: Number(error?.payload?.revision || 0), conflictKeys: error?.payload?.conflictKeys || [] };
      }
      return recordFailure(error, "Upload failed");
    }
  }

  function logicalPatchBatches(changes, deletedKeys = []) {
    const changeMap = new Map(Object.entries(changes || {}).filter(([key]) => !!String(key || "").trim()));
    const deleted = [...new Set((deletedKeys || []).map(key => String(key || "").trim()).filter(Boolean))]
      .filter(key => !changeMap.has(key));
    const ordered = [
      ...[...changeMap.keys()].map(key => ({ key, deleted: false })),
      ...deleted.map(key => ({ key, deleted: true }))
    ];
    const batches = [];
    for (let start = 0; start < ordered.length; start += MAX_PUSH_KEYS) {
      const slice = ordered.slice(start, start + MAX_PUSH_KEYS);
      const batchChanges = {};
      const batchDeleted = [];
      for (const item of slice) {
        if (item.deleted) batchDeleted.push(item.key);
        else batchChanges[item.key] = changeMap.get(item.key);
      }
      batches.push({ changes: batchChanges, deletedKeys: batchDeleted });
    }
    return batches;
  }

  async function pushPatchBatches(changes, deletedKeys = [], options = {}) {
    const batches = logicalPatchBatches(changes, deletedKeys);
    if (!batches.length) return { ok: true, applied: 0, revision: options.baseRevision ?? null };
    let revision = options.baseRevision == null ? null : Number(options.baseRevision || 0);
    let applied = 0;
    for (let index = 0; index < batches.length; index += 1) {
      const batch = batches[index];
      const isLast = index === batches.length - 1;
      const result = await pushPatch(batch.changes, batch.deletedKeys, {
        baseRevision: revision,
        // Only mark the local storage revision as synced after every logical
        // batch made it to the server.
        localRevision: isLast ? Number(options.localRevision || 0) : 0,
        force: !!options.force
      });
      if (!result?.ok) return result;
      applied += Number(result.applied || Object.keys(batch.changes).length + batch.deletedKeys.length);
      revision = Number(result.revision || revision || 0);
    }
    return { ok: true, applied, revision };
  }

  async function pushFullLocalSettings({ baseRevision = null, force = false } = {}) {
    const { prefs } = await getSyncContext();
    const local = await currentLocalSettings(prefs);
    const entries = Object.entries(local.settings);
    if (!entries.length) {
      await saveStatePatch({ lastLocalStorageRevision: local.localRevision, lastSyncAt: now(), lastStatus: "Nothing selected to upload", lastError: "", lastErrorAt: 0 });
      const currentPrefs = (await getSyncContext()).prefs;
      await saveDevicePrefs({ ...currentPrefs, fullUploadNeeded: false });
      return { ok: true, applied: 0 };
    }

    const result = await pushPatchBatches(local.settings, [], {
      baseRevision,
      localRevision: local.localRevision,
      force
    });
    if (!result?.ok) return result;
    const applied = Number(result.applied || entries.length);
    await saveStatePatch({ lastLocalStorageRevision: local.localRevision, lastStatus: `Uploaded ${applied} settings`, lastError: "", lastErrorAt: 0 });
    const currentPrefs = (await getSyncContext()).prefs;
    await saveDevicePrefs({ ...currentPrefs, fullUploadNeeded: false });
    return { ok: true, applied, revision: result.revision };
  }

  async function applyRemotePayload(changes, deletedKeys, prefs, { dataOnly = false } = {}) {
    // QoL lists are NOT settings: never insert transport keys into the granular
    // settings index, and never overwrite whole lists from a single device.
    const incomingData = Object.entries(changes || {}).filter(([key]) => parseListDataKey(key));
    const deletedData = (deletedKeys || []).filter(key => parseListDataKey(key));
    if (incomingData.length || deletedData.length) {
      const ledger = await readListLedger();
      for (const [key, value] of incomingData) {
        const parsed = parseListDataKey(key);
        if (parsed && listMayDownload(prefs, parsed.scope)) ledger.cloud[key] = value;
      }
      for (const key of deletedData) delete ledger.cloud[key];
      await writeListLedger(ledger);
    }
    const ordinaryChanges = dataOnly || !canAutoDownload(prefs) ? {} :
      Object.fromEntries(Object.entries(changes || {}).filter(([key]) => !parseListDataKey(key)));
    const ordinaryDeletes = dataOnly || !canAutoDownload(prefs) ? [] :
      (deletedKeys || []).filter(key => !parseListDataKey(key));
    const filtered = filterChangesForDevice(ordinaryChanges, ordinaryDeletes, prefs);
    const changeEntries = Object.entries(filtered.changes);
    const deletes = filtered.deletedKeys;
    if (!changeEntries.length && !deletes.length) return { changed: 0 };

    const first = await storageGet([INDEX_KEY]);
    const index = new Set((Array.isArray(first[INDEX_KEY]) ? first[INDEX_KEY] : []).map(String).filter(Boolean));
    const setPayload = { [MIGRATION_KEY]: true };
    const removeKeys = [];

    for (const [name, value] of changeEntries) {
      const key = `${GRANULAR_PREFIX}${name}`;
      remoteExpectedWrites.set(key, { deleted: false, value });
      setPayload[key] = value;
      index.add(name);
    }
    for (const name of deletes) {
      const key = `${GRANULAR_PREFIX}${name}`;
      remoteExpectedWrites.set(key, { deleted: true });
      removeKeys.push(key);
      index.delete(name);
    }
    setPayload[INDEX_KEY] = [...index].sort();

    if (removeKeys.length && !await storageRemove(removeKeys)) throw Error("Could not apply cloud setting removals");
    if (!await storageSet(setPayload)) throw Error("Could not apply cloud settings");
    return { changed: changeEntries.length + deletes.length };
  }

  async function observeRemoteRevision({ since = null, persist = true } = {}) {
    const { state, auth } = await getSyncContext();
    if (!state.accountId || !auth.token) return { ok: false, error: "not_linked" };
    let cursor = since == null ? state.lastRevision : Math.max(0, Number(since || 0));
    let finalRevision = cursor;
    try {
      let completed = false;
      for (let page = 0; page < 40; page += 1) {
        const result = await api(`/v1/sync?since=${encodeURIComponent(cursor)}`, { token: auth.token });
        finalRevision = Math.max(finalRevision, Number(result.revision || 0));
        if (!result.hasMore) { completed = true; break; }
        const nextCursor = Math.max(cursor, Number(result.maxReturnedRevision || cursor));
        if (nextCursor <= cursor) throw Error("Cloud revision pagination did not advance");
        cursor = nextCursor;
      }
      if (!completed) throw Error("Cloud revision pagination exceeded 40 pages");
      if (persist) await saveStatePatch({ lastRevision: finalRevision, lastSyncAttemptAt: now(), lastError: "", lastErrorAt: 0 });
      return { ok: true, revision: finalRevision };
    } catch (error) {
      return recordFailure(error, "Could not read cloud revision");
    }
  }

  async function pullRemote({ since = null, force = false, full = false, dataOnly = false } = {}) {
    const { state, auth, prefs } = await getSyncContext();
    if (!state.accountId || !auth.token) return { ok: false, skipped: true, reason: "not-linked" };
    if (!force && (state.paused || state.automatic === false || (!canAutoDownload(prefs) && !anyListsActive(prefs)))) {
      return { ok: false, skipped: true, reason: "download-disabled-on-this-device" };
    }

    let cursor = full ? 0 : (since == null ? state.lastRevision : Math.max(0, Number(since || 0)));
    let finalRevision = cursor;
    let changed = 0;
    try {
      await initializeSelectedLists(prefs);
      let completed = false;
      for (let page = 0; page < 40; page += 1) {
        const result = await api(`/v1/sync?since=${encodeURIComponent(cursor)}`, { token: auth.token });
        const applied = await applyRemotePayload(result.changes || {}, result.deletedKeys || [], prefs, { dataOnly });
        changed += Number(applied.changed || 0);
        finalRevision = Math.max(finalRevision, Number(result.revision || 0));
        if (!result.hasMore) { completed = true; break; }
        const nextCursor = Math.max(cursor, Number(result.maxReturnedRevision || cursor));
        if (nextCursor <= cursor) throw new Error("Sync pagination stopped before all cloud data was read");
        cursor = nextCursor;
      }
      if (!completed) throw new Error("Sync has more than 40 cloud pages; no list merge was applied");
      // Only merge after the entire response was received. Never partially
      // remove local IDs if the cloud read has failed halfway through.
      await mergeRemoteLists(prefs);
      const local = await storageGet([REVISION_KEY]);
      await saveStatePatch({
        ...(dataOnly ? {lastListRevision:finalRevision} : {lastRevision:finalRevision}),
        lastSyncAt: now(),
        lastSyncAttemptAt: now(),
        lastError: "",
        lastErrorAt: 0,
        lastStatus: changed ? `Downloaded ${changed} setting${changed === 1 ? "" : "s"}` : "Up to date",
        ...(dataOnly ? {} : {lastLocalStorageRevision: state.lastLocalStorageRevision || Number(local[REVISION_KEY] || 0) || 0})
      });
      if (!dataOnly && (full || prefs.fullDownloadNeeded)) {
        const currentPrefs = (await getSyncContext()).prefs;
        await saveDevicePrefs({ ...currentPrefs, fullDownloadNeeded: false });
      }
      return { ok: true, changed, revision: finalRevision };
    } catch (error) {
      return recordFailure(error, "Download failed");
    }
  }

  // ID-only list sync avoids copying private chat content, archived bot copies,
  // images, or entire bot records to the settings server. The per-device journal
  // has one latest operation per ID, so repeated refreshes don't add duplicates.
  // Recover missed additions without manufacturing a recent unblock/reblock.
  // Missing members or a known newer tombstone require explicit reconciliation.
  function reconcileListJournal(ledger, scope, ids) {
    const prior=ledger.lastIds[scope];
    const known=Array.isArray(prior);
    const current=new Set(ids), before=new Set(known?prior:[]);
    const ops=ledger.local[scope]||{}, best=new Map(Object.entries(ops));
    const valid=op=>Array.isArray(op)&&Number.isFinite(Number(op[0]))&&Number(op[0])>0&&(op[1]===0||op[1]===1);
    for (const [key,snapshot] of Object.entries(ledger.cloud||{})) {
      if (parseListDataKey(key)?.scope!==scope||!Array.isArray(snapshot?.entries)) continue;
      for(const [id,stamp,enabled] of snapshot.entries) {
        if(validListMember(id)&&valid([stamp,enabled])) best.set(id,chooseListOp(best.get(id),[stamp,enabled]));
      }
    }
    if(known&&prior.some(id=>!current.has(id)&&(!valid(best.get(id))||best.get(id)[1]!==0))) {
      throw Error("Cloud sync retained "+scope+": local removals are not journaled. Review the local list before retrying.");
    }
    const recovered=[];
    for (const id of ids) {
      const op=best.get(id);
      if(op!==undefined&&!valid(op)) throw Error("Invalid "+scope+" journal operation; local data retained");
      if(known&&!before.has(id)&&op?.[1]===0) throw Error("Cloud sync retained "+scope+": a new local member conflicts with a recorded removal. Re-block explicitly to reconcile.");
      if(op===undefined) recovered.push(id);
    }
    if(known&&!recovered.length&&ids.length===prior.length&&ids.every(id=>before.has(id))) return false;
    ledger.local[scope]=ops;
    const dirty=new Set(ledger.dirty[scope]||[]);
    for(const id of recovered){ops[id]=[1,1];dirty.add(listShard(id));}
    ledger.dirty[scope]=[...dirty];
    ledger.lastIds[scope]=ids;
    return true;
  }
  async function initializeSelectedLists(prefs) {
    const ledger=await readListLedger();
    let modified=false;
    for(const [scope,info] of Object.entries(LIST_SOURCES)){
      if(prefs.listModes[scope]==='off')continue;
      const row=await storageGet([info.storage]);
      requireListShape(scope,row[info.storage],!ledger.lastIds[scope]?.length);
      if(reconcileListJournal(ledger,scope,listIds(row[info.storage],scope)))modified=true;
    }
    if(modified)await writeListLedger(ledger);
    return {ok:true};
  }

  async function recordLocalListChange(scope, value) {
    const { prefs } = await getSyncContext();
    if (prefs.listModes[scope] === "off") return;
    requireListShape(scope,value);
    const actual = await storageGet([LIST_SOURCES[scope].storage]);
    requireListShape(scope,actual[LIST_SOURCES[scope].storage]);
    const next = listIds(value, scope);
    if (JSON.stringify(next)!==JSON.stringify(listIds(actual[LIST_SOURCES[scope].storage],scope))) {
      throw Error("Stale saved-list notification; no deletion journaled");
    }
    const expected = expectedListWrites.get(scope);
    if (expected && JSON.stringify(next) === expected) {
      expectedListWrites.delete(scope);
      return;
    }
    expectedListWrites.delete(scope);
    const ledger = await readListLedger();
    if (!Array.isArray(ledger.lastIds[scope])) {
      // Never guess which old entries were removed before syncing was enabled.
      await initializeSelectedLists(prefs);
      return;
    }
    const before = new Set(ledger.lastIds[scope]);
    const after = new Set(next);
    const additions = next.filter(id => !before.has(id));
    const removals = [...before].filter(id => !after.has(id));
    if (!additions.length && !removals.length) return;
    requireSafeRemovalBatch(scope,before.size,removals.length);
    ledger.lastIds[scope] = next;
    ledger.local[scope] = ledger.local[scope] || {};
    ledger.dirty[scope] = ledger.dirty[scope] || [];
    // If a download-only device changes locally, keep the change local. It
    // becomes publishable only when upload is explicitly selected later.
    const stamp = now();
    for (const [ids, enabled] of [[additions, 1], [removals, 0]]) {
      for (const id of ids) {
        ledger.local[scope][id] = [stamp, enabled];
        const shard = listShard(id);
        if (!ledger.dirty[scope].includes(shard)) ledger.dirty[scope].push(shard);
      }
    }
    await writeListLedger(ledger);
    if (listMayUpload(prefs, scope)) {
      pendingListSources.add(scope);
      clearTimeout(listSyncTimer);
      await armAndroidListUpload();
    }
  }

  function exceptionRuleHash(values) {
    const normalized = [...new Set((Array.isArray(values) ? values : []).map(v => String(v || "").normalize("NFKC").trim().toLocaleLowerCase()).filter(Boolean))].sort();
    let hash = 2166136261;
    for (const c of normalized.join("\u001f")) { hash ^= c.charCodeAt(0); hash = Math.imul(hash, 16777619); }
    return `${normalized.length}:${(hash >>> 0).toString(16)}`;
  }
  async function rememberRemoteUnblocks(ids) {
    const r = await storageGet(["dsSettingV1:blockedWords", "dsSettingV1:blockedTags", "autoBlockWordExceptionsV1", "autoBlockTagExceptionsV1"]);
    const out = {};
    for (const [rulesSetting, storageKey] of [["blockedWords", "autoBlockWordExceptionsV1"], ["blockedTags", "autoBlockTagExceptionsV1"]]) {
      const rulesKey = exceptionRuleHash(r[`dsSettingV1:${rulesSetting}`]);
      if (rulesKey.startsWith("0:")) continue;
      const previous = r[storageKey];
      const value = previous?.rulesKey === rulesKey && previous.ids && typeof previous.ids === "object" ? { ...previous.ids } : {};
      for (const id of ids) value[id] = now();
      const trimmed = Object.entries(value).sort((a,b) => Number(b[1] || 0) - Number(a[1] || 0)).slice(0,1000);
      out[storageKey] = { version: 1, rulesKey, ids: Object.fromEntries(trimmed) };
    }
    if (Object.keys(out).length) await storageSet(out);
  }

  async function mergeRemoteLists(prefs) {
    const ledger = await readListLedger();
    for (const [scope, info] of Object.entries(LIST_SOURCES)) {
      if (!listMayDownload(prefs, scope)) continue;
      const best = {};
      for (const [id, op] of Object.entries(ledger.local[scope] || {})) best[id] = op;
      for (const [key, snapshot] of Object.entries(ledger.cloud || {})) {
        if (parseListDataKey(key)?.scope !== scope || !Array.isArray(snapshot?.entries)) continue;
        for (const [id, timestamp, enabled] of snapshot.entries) {
          if (!validListMember(id) || (id.startsWith("name:") && scope !== "blockedBots")) continue;
          best[id] = chooseListOp(best[id], [timestamp, enabled]);
        }
      }
      const data = await storageGet([info.storage]);
      const oldValue = data[info.storage];
      requireListShape(scope,oldValue,(ledger.lastIds[scope] || []).length === 0);
      const oldIds = listIds(oldValue, scope);
      requireAccountedList(scope,oldIds,best);
      // Never drop a mirror-only block simply because a primary projection is smaller.
      const beforeMirror = scope === "blockedBots" ? await storageGet([`${GRANULAR_PREFIX}blockedBotIds`, `${GRANULAR_PREFIX}blockedBotNames`, INDEX_KEY]) : null;
      if (beforeMirror) {
        for (const key of [`${GRANULAR_PREFIX}blockedBotIds`, `${GRANULAR_PREFIX}blockedBotNames`, INDEX_KEY]) {
          if (Object.hasOwn(beforeMirror,key) && !Array.isArray(beforeMirror[key])) throw Error("Invalid blocked mirror or settings index; local data retained");
        }
        const mirrored = listIds({ids:beforeMirror[`${GRANULAR_PREFIX}blockedBotIds`],names:beforeMirror[`${GRANULAR_PREFIX}blockedBotNames`]},scope);
        requireAccountedList(scope,[...new Set([...oldIds,...mirrored])],best);
      }
      const nextIds = Object.keys(best).filter(id => validJournalOp(best[id]) && best[id][1] === 1).sort();
      // DS_ANDROID_V073_BLOCKED_MIRROR_PARITY: QoL 0.2.73's blocked-list
      // fallback repair is APK-owned on Android, in both WebView bridges.
      const listUnchanged = JSON.stringify(oldIds) === JSON.stringify(nextIds);
      let mirror = beforeMirror;
      if (listUnchanged && scope === "blockedBots") {
        // Repair stale granular fallbacks even if the primary list matches.
        // Only read these small keys when the primary list is current.
        // Use the same authoritative mirror snapshot for comparison and CAS.
        const index = Array.isArray(mirror[INDEX_KEY]) ? mirror[INDEX_KEY] : [];
        const mirrorIds = listIds({ ids: mirror[`${GRANULAR_PREFIX}blockedBotIds`], names: mirror[`${GRANULAR_PREFIX}blockedBotNames`] }, scope);
        if (index.includes("blockedBotIds") && index.includes("blockedBotNames") &&
            JSON.stringify(mirrorIds) === JSON.stringify(nextIds)) continue;
      } else if (listUnchanged) continue;
      const removed = scope === "blockedBots" ? oldIds.filter(id => !id.startsWith("name:") && !nextIds.includes(id)) : [];
      const value = info.kind === "array" ? nextIds : {
        ...(oldValue && typeof oldValue === "object" ? oldValue : {}),
        ids: nextIds.filter(id => !id.startsWith("name:")),
        ...(scope === "blockedBots" ? { names: nextIds.filter(id => id.startsWith("name:")).map(id => id.slice(5)) } : {})
      };
      expectedListWrites.set(scope, JSON.stringify(nextIds));
      const payload = { [info.storage]: value };
      if (scope === "blockedBots") {
        // Keep older QoL granular blocked-ID fallbacks aligned so an
        // unblocked bot is not re-blocked after the next page load.
        const prior = mirror || await storageGet([INDEX_KEY]);
        const index = new Set(Array.isArray(prior[INDEX_KEY]) ? prior[INDEX_KEY] : []);
        const idsKey = `${GRANULAR_PREFIX}blockedBotIds`;
        const namesKey = `${GRANULAR_PREFIX}blockedBotNames`;
        payload[idsKey] = value.ids;
        payload[namesKey] = value.names;
        if (!index.has("blockedBotIds") || !index.has("blockedBotNames")) {
          index.add("blockedBotIds"); index.add("blockedBotNames");
          payload[INDEX_KEY] = [...index].sort();
        }
      }
      const expected = {[info.storage]:oldValue ?? null,[LIST_LEDGER_KEY]:JSON.parse(cloudLedgerBaselines.get(ledger))};
      if (beforeMirror) {
        for (const key of [`${GRANULAR_PREFIX}blockedBotIds`, `${GRANULAR_PREFIX}blockedBotNames`, INDEX_KEY]) expected[key] = beforeMirror[key] ?? null;
      }
      const nextLedger = {...ledger,lastIds:{...ledger.lastIds,[scope]:nextIds}};
      payload[LIST_LEDGER_KEY] = nextLedger;
      try {
        await compareCloudStorage(expected,payload);
        // The list, mirrors and ledger are now one recoverable native commit.
        ledger.lastIds[scope] = nextIds;
        cloudLedgerBaselines.set(ledger,JSON.stringify(ledger));
        const verified = await storageGet([info.storage]);
        requireListShape(scope,verified[info.storage]);
        if (JSON.stringify(listIds(verified[info.storage],scope)) !== JSON.stringify(nextIds)) throw Error(`Could not verify merged ${scope} list`);
        if (removed.length) await rememberRemoteUnblocks(removed);
      } catch (error) {
        expectedListWrites.delete(scope);
        throw error;
      }
    }
    await writeListLedger(ledger);
  }

  const ANDROID_LIST_DELAYS = new Set([2,5,15,30,60,180,720]);
  function androidListDelay(prefs,scope) {
    const n=Number(prefs.listUploadDelayMinutes?.[scope]);
    return ANDROID_LIST_DELAYS.has(n)?n:(scope==='blockedBots'?2:60);
  }
  function androidListDue(ledger,prefs,scope) {
    const shards = new Set(ledger.dirty[scope] || []);
    if (!listMayUpload(prefs,scope) || !shards.size) return Infinity;
    let stamp=0;
    for (const [id,op] of Object.entries(ledger.local[scope]||{})) {
      if (shards.has(listShard(id)) && validJournalOp(op)) stamp=Math.max(stamp,Number(op[0]));
    }
    return Math.min(stamp,Date.now()) + androidListDelay(prefs,scope)*60000;
  }
  let androidListArmEpoch=0;
  async function armAndroidListUpload() {
    if (IS_ANDROID_OPTIONS || !syncForeground()) return;
    const epoch=++androidListArmEpoch;
    clearTimeout(listSyncTimer); listSyncTimer=null;
    const {state,auth,prefs}=await getSyncContext();
    if (!state.accountId || !auth.token || state.paused || state.automatic===false) return;
    const ledger=await readListLedger();
    const due=Math.min(...LIST_NAMES.map(scope=>androidListDue(ledger,prefs,scope)));
    if (!Number.isFinite(due) || !syncForeground()) return;
    const backoff=await getCloudBackoff();
    if(epoch!==androidListArmEpoch || !syncForeground())return;
    listSyncTimer=setTimeout(()=>{
      if(epoch!==androidListArmEpoch)return;
      listSyncTimer=null;
      queued(()=>syncListData({uploadDueOnly:true})).then(result=>{
        if(epoch!==androidListArmEpoch||!syncForeground())return;
        listSyncTimer=setTimeout(()=>armAndroidListUpload().catch(()=>{}),result?.ok?1200:900000);
      },()=>{
        if(epoch===androidListArmEpoch&&syncForeground())listSyncTimer=setTimeout(()=>armAndroidListUpload().catch(()=>{}),900000);
      });
    },Math.max(1200,due-Date.now(),Number(backoff.until||0)-Date.now()));
  }
  async function syncListData({ explicit = false, uploadDueOnly = false } = {}) {
    const { state, auth, prefs } = await getSyncContext();
    if (!state.accountId || !auth.token) return { ok: false, error: "not_linked" };
    if ((state.paused || state.automatic===false) && !explicit) return { ok: true, skipped: true, reason: "paused" };
    if (!anyListsActive(prefs)) return { ok: true, lists: 0, skipped: true };
    await initializeSelectedLists(prefs);
    let revision = state.lastRevision;
    const hasDownloads = !uploadDueOnly && (explicit || prefs.syncIntervalMinutes!==0) && LIST_NAMES.some(scope => listMayDownload(prefs, scope));
    if (!hasDownloads) {
      const pending = await readListLedger();
      if (!LIST_NAMES.some(scope => listMayUpload(prefs, scope) && (pending.dirty[scope] || []).length && (explicit || androidListDue(pending,prefs,scope)<=Date.now()))) {
        pendingListSources.clear();
        return {ok:true,lists:0,skipped:true,reason:"no-local-list-changes"};
      }
    }
    if (hasDownloads) {
      // Use a dedicated list cursor. Settings-only uploads may have advanced
      // the settings cursor without actually downloading the saved lists.
      const listState = (await getSyncContext()).state;
      const pulled = await pullRemote({ since: listState.lastListRevision, force: true, dataOnly: true });
      if (!pulled?.ok) return pulled;
      revision = pulled.revision;
    } else {
      const observed = await observeRemoteRevision({persist:false});
      if (!observed?.ok) return observed;
      revision = observed.revision;
    }
    let applied = 0;
    let ledger = await readListLedger();
    for (const scope of LIST_NAMES) {
      if (!listMayUpload(prefs, scope) || (!explicit && androidListDue(ledger,prefs,scope)>Date.now())) continue;
      const dirty = [...new Set(ledger.dirty[scope] || [])].sort((a,b) => a-b);
      if (dirty.length) {
        const current = await storageGet([LIST_SOURCES[scope].storage]);
        const value = current[LIST_SOURCES[scope].storage];
        requireListShape(scope,value,(ledger.lastIds[scope]||[]).length===0);
        if (JSON.stringify(listIds(value,scope)) !== JSON.stringify(ledger.lastIds[scope]||[])) throw Error(`Cloud ${scope} changed since journal; upload quarantined`);
        const operations = Object.entries(ledger.local[scope]||{});
        if (operations.some(([,op])=>!validJournalOp(op))) throw Error(`Invalid ${scope} journal operation`);
        const dirtySet = new Set(dirty);
        requireSafeRemovalBatch(scope,operations.length,operations.filter(([id,op])=>dirtySet.has(listShard(id))&&op[1]===0).length);
      }
      for (const shard of dirty) {
        const entries = Object.entries(ledger.local[scope] || {})
          .filter(([id]) => listShard(id) === shard)
          .map(([id, op]) => [id, Number(op[0]) || 1, Number(op[1]) === 1 ? 1 : 0]);
        const key = listDataKey(scope, state.deviceId, shard);
        const patch = { [key]: { version: 1, scope, entries } };
        let result = await pushPatch(patch, [], { force: true, baseRevision: revision });
        if (result?.conflict) {
          const latest = await observeRemoteRevision({persist:false});
          if (!latest?.ok) return latest;
          revision = latest.revision;
          result = await pushPatch(patch, [], { force: true, baseRevision: revision });
        }
        if (!result?.ok) return result;
        revision = Number(result.revision || revision);
        applied++;
        ledger.dirty[scope] = (ledger.dirty[scope] || []).filter(value => value !== shard);
        await writeListLedger(ledger); // checkpoint each successful shard
      }
    }
    await saveStatePatch({ lastStatus: applied ? `Synced ${applied} saved-list part${applied === 1 ? "" : "s"}` : "Saved lists up to date" });
    pendingListSources.clear();
    return { ok: true, lists: applied, revision };
  }

  async function mergeConflictArrays(changes, conflictKeys = []) {
    const keys = new Set((conflictKeys || []).map(String));
    if (!keys.size) return { ...(changes || {}) };
    const storageKeys = [...keys].filter(key => MERGEABLE_SET_KEYS.has(key)).map(key => `${GRANULAR_PREFIX}${key}`);
    const current = storageKeys.length ? await storageGet(storageKeys) : {};
    const merged = { ...(changes || {}) };
    for (const key of keys) {
      if (!MERGEABLE_SET_KEYS.has(key) || !Array.isArray(merged[key])) continue;
      const remoteValue = current[`${GRANULAR_PREFIX}${key}`];
      if (!Array.isArray(remoteValue)) continue;
      const seen = new Set();
      merged[key] = [...remoteValue, ...merged[key]].filter(value => {
        const marker = typeof value === "string" ? value.trim().toLocaleLowerCase() : JSON.stringify(value);
        if (!marker || seen.has(marker)) return false;
        seen.add(marker);
        return true;
      });
    }
    return merged;
  }

  async function manualUpload() {
    const context = await getSyncContext();
    if (!context.state.accountId || !context.auth.token) return { ok: false, error: "not_linked", message: "This device is not linked to a QoL account." };
    const observed = await observeRemoteRevision();
    if (!observed?.ok) return observed;
    let result = await pushFullLocalSettings({ baseRevision: observed.revision, force: true });
    if (result?.conflict) {
      const latest = await observeRemoteRevision();
      if (!latest?.ok) return latest;
      result = await pushFullLocalSettings({ baseRevision: latest.revision, force: true });
    }
    if (result?.ok) await observeRemoteRevision();
    return result;
  }

  async function manualDownload() {
    return pullRemote({ since: 0, force: true, full: true });
  }

  async function syncNowInternal(options={}) {
    try{return await syncNowCore(options);}catch(error){return recordFailure(error,"Saved-list or settings sync failed");}
  }
  async function syncNowCore({ forceFullRecovery = false, explicit = false } = {}) {
    const { state, auth, prefs } = await getSyncContext();
    if (!state.accountId || !auth.token) return { ok: false, error: "not_linked", message: "This device is not linked to a QoL account." };
    if (state.paused && !explicit) return { ok: false, error: "paused", message: "Automatic sync is paused on this device." };

    const localBefore = await storageGet([REVISION_KEY]);
    const localRevision = Number(localBefore[REVISION_KEY] || 0) || 0;
    const hadUnsyncedLocalRevision = localRevision > Number(state.lastLocalStorageRevision || 0);

    if (prefs.mode === "manual" || prefs.mode === "off") {
      if (prefs.mode === "manual" && explicit) {
        const downloaded = await manualDownload();
        if (!downloaded?.ok) return downloaded;
        const uploaded = await manualUpload();
        if (!uploaded?.ok) return uploaded;
      }
      return syncListData({ explicit });
    }

    if (prefs.mode === "upload-only") {
      if (!explicit && !forceFullRecovery && !hadUnsyncedLocalRevision && !prefs.fullUploadNeeded) {
        return syncListData({ explicit });
      }
      const uploaded = await manualUpload();
      if (!uploaded?.ok) return uploaded;
      return syncListData({ explicit });
    }

    if (!explicit && prefs.syncIntervalMinutes===0) return syncListData({uploadDueOnly:true});
    const pulled = await pullRemote({ full: prefs.fullDownloadNeeded });
    if (!pulled?.ok) return pulled;

    if (prefs.mode === "download-only") {
      // Local edits are intentionally not cloud-authoritative on this device.
      await saveStatePatch({ lastLocalStorageRevision: localRevision });
      return syncListData({ explicit });
    }

    if (forceFullRecovery || hadUnsyncedLocalRevision || prefs.fullUploadNeeded) {
      const afterPullState = (await getSyncContext()).state;
      const pushed = await pushFullLocalSettings({ baseRevision: afterPullState.lastRevision });
      if (!pushed?.ok) return pushed;
      const repulled = await pullRemote();
      if (!repulled?.ok) return repulled;
    }

    return syncListData({ explicit });
  }

  async function createAccount(meta = {}) {
    const current = await getStateAndAuth();
    if (current.state.accountId && current.auth.token) return { ok: false, error: "already_linked", message: "This device is already linked." };

    try {
      const result = await api("/v1/account", {
        method: "POST",
        body: {
          deviceName: String(meta.deviceName || "QoL desktop").slice(0, 80),
          platform: String(meta.platform || "desktop").slice(0, 40),
          clientVersion: String(meta.clientVersion || "0.2.26").slice(0, 40)
        }
      });
      const state = {
        ...normalizeState(current.state),
        deviceId: String(result.deviceId || current.state.deviceId || randomUuid()),
        accountId: String(result.accountId || ""),
        linkedAt: now(),
        automatic: true,
        paused: false,
        lastRevision: Math.max(0, Number(result.revision || 0)),
        lastSyncAt: 0,
        lastSyncAttemptAt: now(),
        lastError: "",
        lastErrorAt: 0,
        lastStatus: "Account created"
      };
      await storageSet({
        [STATE_KEY]: state,
        [AUTH_KEY]: { token: String(result.deviceToken || "") },
        [DEVICE_PREFS_KEY]: normalizeDevicePrefs({ mode: "upload-only", allowedKeys: null, scopes: [], fullUploadNeeded: true, fullDownloadNeeded: false })
      });
      await ensureSyncAlarm();
      const pushed = await pushFullLocalSettings({ baseRevision: state.lastRevision, force: true });
      if (!pushed?.ok) {
        return {
          ok: true,
          accountId: state.accountId,
          deviceId: state.deviceId,
          initialSyncOk: false,
          sync: pushed
        };
      }
      await observeRemoteRevision();
      return {
        ok: true,
        accountId: state.accountId,
        deviceId: state.deviceId,
        initialSyncOk: true,
        sync: pushed
      };
    } catch (error) {
      return recordFailure(error, "Account creation failed");
    }
  }

  async function linkAccount(code, meta = {}, initialOptions = {}) {
    const normalizedCode = String(code || "").trim();
    if (!normalizedCode) return { ok: false, error: "missing_code", message: "Enter a link code first." };
    const current = await getStateAndAuth();
    if (current.state.accountId && current.auth.token) return { ok: false, error: "already_linked", message: "This device is already linked." };

    try {
      const result = await api("/v1/link", {
        method: "POST",
        body: {
          code: normalizedCode,
          deviceName: String(meta.deviceName || "QoL desktop").slice(0, 80),
          platform: String(meta.platform || "desktop").slice(0, 40),
          clientVersion: String(meta.clientVersion || "0.2.26").slice(0, 40)
        }
      });
      const state = {
        ...normalizeState(current.state),
        deviceId: String(result.deviceId || current.state.deviceId || randomUuid()),
        accountId: String(result.accountId || ""),
        linkedAt: now(),
        automatic: true,
        paused: false,
        lastRevision: 0,
        lastSyncAt: 0,
        lastSyncAttemptAt: now(),
        lastError: "",
        lastErrorAt: 0,
        lastStatus: "Linked — waiting for this device's sync choices"
      };
      await storageSet({
        [STATE_KEY]: state,
        [AUTH_KEY]: { token: String(result.deviceToken || "") },
        [DEVICE_PREFS_KEY]: normalizeDevicePrefs({
          mode: initialOptions?.mode === "download-only" ? "download-only" : "off",
          allowedKeys: null,
          listModes: initialOptions?.blockedOnly ? { blockedBots: "two-way" } : {},
          fullDownloadNeeded: initialOptions?.mode === "download-only", fullUploadNeeded: false
        })
      });
      const context = await getSyncContext();
      await ensureSyncAlarm();
      let firstSync = { ok: true, changed: 0, skipped: true };
      if (context.prefs.mode === "download-only") firstSync = await pullRemote({ since: 0, force: true, full: true });
      if (context.prefs.listModes.blockedBots === "two-way" && firstSync?.ok) {
        firstSync = await syncListData({ explicit: true });
      }
      const local = await storageGet([REVISION_KEY]);
      await saveStatePatch({ lastLocalStorageRevision: Number(local[REVISION_KEY] || 0) || 0 });
      return {
        ok: true,
        accountId: state.accountId,
        deviceId: state.deviceId,
        initialSyncOk: !!firstSync?.ok,
        sync: firstSync
      };
    } catch (error) {
      return recordFailure(error, "Link failed");
    }
  }

  async function createLinkCode() {
    const { state, auth } = await getStateAndAuth();
    if (!state.accountId || !auth.token) return { ok: false, error: "not_linked", message: "Create or link a QoL account first." };
    try {
      return await api("/v1/link-code", { method: "POST", token: auth.token, body: {} });
    } catch (error) {
      return recordFailure(error, "Could not create link code");
    }
  }

  async function listDevices() {
    const { state, auth } = await getStateAndAuth();
    if (!state.accountId || !auth.token) return { ok: false, error: "not_linked", message: "This device is not linked." };
    try {
      return await api("/v1/devices", { token: auth.token });
    } catch (error) {
      return recordFailure(error, "Could not load devices");
    }
  }

  async function revokeDevice(deviceId) {
    const { state, auth } = await getStateAndAuth();
    if (!state.accountId || !auth.token) return { ok: false, error: "not_linked", message: "This device is not linked." };
    const target = String(deviceId || "").trim();
    if (!target) return { ok: false, error: "missing_device", message: "Choose a device first." };
    try {
      const result = await api(`/v1/devices/${encodeURIComponent(target)}`, { method: "DELETE", token: auth.token });
      if (target === state.deviceId) {
        await disconnectLocal();
      }
      return result;
    } catch (error) {
      return recordFailure(error, "Could not unlink device");
    }
  }

  async function disconnectLocal() {
    const data = await storageGet([STATE_KEY]);
    const current = normalizeState(data[STATE_KEY]);
    const next = {
      ...current,
      deviceId: randomUuid(),
      deviceCreatedAt: now(),
      accountId: "",
      linkedAt: 0,
      automatic: true,
      paused: false,
      lastRevision: 0,
      lastSyncAt: 0,
      lastSyncAttemptAt: 0,
      lastLocalStorageRevision: 0,
      lastError: "",
      lastErrorAt: 0,
      lastStatus: "Not linked"
    };
    await storageRemove([AUTH_KEY, DEVICE_PREFS_KEY]);
    await storageSet({ [STATE_KEY]: next });
    try { await chrome.alarms.clear(ALARM_NAME); } catch {}
    pendingLocalPatch.clear();
    pendingLocalDeleted.clear();
    return { ok: true };
  }

  async function setPaused(paused) {
    const { state, auth } = await getStateAndAuth();
    if (!state.accountId || !auth.token) return { ok: false, error: "not_linked", message: "This device is not linked." };
    await saveStatePatch({ paused: !!paused, lastStatus: paused ? "Paused" : "Resumed" });
    await ensureSyncAlarm();
    if (!paused) return syncNowInternal();
    return { ok: true, paused: true };
  }

  async function setDevicePrefs(input = {}) {
    const context = await getSyncContext();
    const previous = context.prefs;
    const requested = normalizeDevicePrefs({ ...previous, ...(input || {}) });
    const allowedChanged = !sameAllowedKeys(previous.allowedKeys, requested.allowedKeys);
    const uploadBecameActive = !canAutoUpload(previous) && canAutoUpload(requested);
    const downloadBecameActive = !canAutoDownload(previous) && canAutoDownload(requested);
    const next = {
      ...requested,
      fullUploadNeeded: previous.fullUploadNeeded || allowedChanged || uploadBecameActive,
      fullDownloadNeeded: previous.fullDownloadNeeded || allowedChanged || downloadBecameActive
    };
    await saveDevicePrefs(next);
    if (LIST_NAMES.some(name => listMayDownload(requested, name) && !listMayDownload(previous, name))) {
      // A newly enabled download scope must fetch old cloud data too, not just
      // changes since the previous (unrelated) scope's last revision.
      await saveStatePatch({ lastListRevision: 0 });
    }
    await ensureSyncAlarm();
    if (LIST_NAMES.some(name => requested.listModes[name] !== "off" && previous.listModes[name] === "off")) {
      const initialized = await initializeSelectedLists(next);
      if (!initialized?.ok) return initialized;
    }
    return { ok: true, prefs: next };
  }

  async function status() {
    const { state, auth, prefs } = await getSyncContext();
    return {
      ok: true,
      apiBase: API_BASE,
      linked: !!(state.accountId && auth.token),
      hasCredential: !!auth.token,
      state,
      prefs,
      pendingCount: pendingLocalPatch.size + pendingLocalDeleted.size,
      backoff: await getCloudBackoff(),
      supportedLists: LIST_NAMES
    };
  }

  function schedulePatchPush(localRevision = 0) {
    clearTimeout(pushTimer);
    pushTimer = setTimeout(() => {
      pushTimer = null;
      const changes = Object.fromEntries(pendingLocalPatch);
      const deleted = [...pendingLocalDeleted];
      pendingLocalPatch.clear();
      pendingLocalDeleted.clear();
      queued(async () => {
        const { state, prefs } = await getSyncContext();
        if (state.paused) {
          // Keep lastLocalStorageRevision behind while paused so Resume can
          // detect that local settings changed and perform a recovery sync.
          return;
        }
        if (!canAutoUpload(prefs)) {
          // Download-only/manual devices intentionally do not auto-publish
          // local edits. Switching back to an upload-capable mode marks a full
          // upload as needed in setDevicePrefs().
          await saveStatePatch({ lastLocalStorageRevision: Math.max(Number(state.lastLocalStorageRevision || 0), Number(localRevision || 0)) });
          return;
        }
        let first = await pushPatchBatches(changes, deleted, { localRevision });
        if (first?.conflict) {
          let retryChanges = changes;
          if (prefs.mode === "two-way" && prefs.syncIntervalMinutes===0) return;
          if (prefs.mode === "two-way") {
            const pulled = await pullRemote();
            if (!pulled?.ok) return;
            retryChanges = await mergeConflictArrays(changes, first.conflictKeys);
          } else {
            const observed = await observeRemoteRevision();
            if (!observed?.ok) return;
          }
          const latest = (await getSyncContext()).state;
          first = await pushPatchBatches(retryChanges, deleted, { baseRevision: latest.lastRevision, localRevision });
        }
        if (first?.ok && prefs.mode === "two-way" && prefs.syncIntervalMinutes!==0) await pullRemote();
        else if (first?.ok) await observeRemoteRevision();
      }).catch(() => {});
    }, 650);
  }

  if (!IS_ANDROID_OPTIONS) chrome.storage.onChanged.addListener((changes, areaName) => {
    if (areaName !== "local") return;

    let localRevision = Number(changes?.[REVISION_KEY]?.newValue || 0) || 0;
    let sawLocalSettingChange = false;

    for (const [storageKey, change] of Object.entries(changes || {})) {
      if (!storageKey.startsWith(GRANULAR_PREFIX)) continue;
      const settingKey = storageKey.slice(GRANULAR_PREFIX.length);
      if (!settingKey) continue;

      const expected = remoteExpectedWrites.get(storageKey);
      if (expected) {
        const matches = expected.deleted
          ? change?.newValue === undefined
          : equalValue(change?.newValue, expected.value);
        if (matches) {
          remoteExpectedWrites.delete(storageKey);
          continue;
        }
        remoteExpectedWrites.delete(storageKey);
      }

      sawLocalSettingChange = true;
      if (change?.newValue === undefined) {
        pendingLocalPatch.delete(settingKey);
        pendingLocalDeleted.add(settingKey);
      } else {
        pendingLocalDeleted.delete(settingKey);
        pendingLocalPatch.set(settingKey, change.newValue);
      }
    }

    if (sawLocalSettingChange) schedulePatchPush(localRevision || now());
    for (const [scope, info] of Object.entries(LIST_SOURCES)) {
      if (changes?.[info.storage]) queued(async()=>{try{await recordLocalListChange(scope,changes[info.storage].newValue);}catch(error){await recordFailure(error,"Saved-list change not journaled");}}).catch(()=>{});
    }
  });

  // DS_ANDROID_QOL_293_CLOUD_AUDIT: Cloud-only read-only inspection; no sync writes.
  // Manual, read-only Cloud usage report. Android's app-owned sync shim
  // receives DS_QOL_SYNC_* messages before the downloaded extension runtime.
  // Keep this action in the app bridge and never expose account tokens or IDs.
  async function inspectCloudStorageAndroid() {
    const { state, auth } = await getStateAndAuth();
    if (!state.accountId || !auth.token) return {
      ok: false, error: "not_linked",
      message: "Link this device before checking cloud storage."
    };
    const NAMES = ["blockedBots", "favoriteBots", "laterBots", "notInterestedBots", "openedChats"];
    const values = new Map();
    let cursor = 0, revision = 0, pages = 0, complete = false;
    try {
      for (; pages < 40; pages++) {
        const result = await api(`/v1/sync?since=${encodeURIComponent(cursor)}`, { token: auth.token });
        for (const [key, value] of Object.entries(result.changes || {})) values.set(key, value);
        for (const key of result.deletedKeys || []) values.delete(key);
        revision = Math.max(revision, Number(result.revision || 0));
        if (!result.hasMore) { complete = true; pages++; break; }
        const next = Number(result.maxReturnedRevision || 0);
        if (!Number.isFinite(next) || next <= cursor)
          throw Error("Cloud audit pagination did not advance. No estimate was produced.");
        cursor = next;
      }
      if (!complete) throw Error("Cloud audit exceeded the safe 40-page limit. No partial estimate was reported.");
      const encoder = new TextEncoder();
      const byteSize = value => encoder.encode(value).byteLength;
      const lists = {}, best = {}, devices = {};
      for (const name of NAMES) {
        lists[name] = { cloudParts: 0, recordedOperations: 0, active: 0, removals: 0,
          devices: 0, payloadBytes: 0, local: 0, pendingParts: 0, direction: "off" };
        best[name] = new Map();
        devices[name] = new Set();
      }
      let payloadBytes = 0, settingCount = 0, settingBytes = 0, otherKeys = 0;
      for (const [key, value] of values) {
        const size = byteSize(JSON.stringify(key) + ":" + JSON.stringify(value));
        payloadBytes += size;
        const match = /^qolDataV1_(blockedBots|favoriteBots|laterBots|notInterestedBots|openedChats)_([a-f0-9]{32})_(\d{2})$/.exec(key);
        if (!match || Number(match[3]) > 31) {
          if (key.startsWith("qolDataV1_")) otherKeys++;
          else { settingCount++; settingBytes += size; }
          continue;
        }
        const scope = match[1], summary = lists[scope];
        summary.cloudParts++;
        summary.payloadBytes += size;
        devices[scope].add(match[2]);
        if (!Array.isArray(value?.entries)) continue;
        for (const row of value.entries) {
          if (!Array.isArray(row) || typeof row[0] !== "string") continue;
          const id = row[0];
          if (!(/^[0-9a-f-]{20,80}$/.test(id) ||
                (scope === "blockedBots" && /^name:[^\x00-\x1f]{1,120}$/.test(id)))) continue;
          const op = [Number(row[1]) || 0, Number(row[2]) === 1 ? 1 : 0];
          const old = best[scope].get(id);
          if (!old || op[0] > old[0] || (op[0] === old[0] && op[1] > old[1]))
            best[scope].set(id, op);
          summary.recordedOperations++;
        }
      }
      const localKeys = [...NAMES, "qolSyncDevicePrefsV1", "qolSyncListLedgerV1"];
      const local = await storageGet(localKeys);
      const prefs = local.qolSyncDevicePrefsV1 || {};
      const ledger = local.qolSyncListLedgerV1 || {};
      let pendingParts = 0;
      for (const scope of NAMES) {
        const summary = lists[scope], localValue = local[scope];
        summary.devices = devices[scope].size;
        const ops = [...best[scope].values()];
        summary.active = ops.filter(op => op[1] === 1).length;
        summary.removals = ops.length - summary.active;
        const ids = scope === "openedChats" ? localValue : localValue?.ids;
        summary.local = new Set(Array.isArray(ids) ? ids : []).size;
        if (scope === "blockedBots" && Array.isArray(localValue?.names))
          summary.local += new Set(localValue.names).size;
        summary.direction = String(prefs.listModes?.[scope] || "off");
        summary.pendingParts = new Set(ledger.dirty?.[scope] || []).size;
        pendingParts += summary.pendingParts;
      }
      return { ok: true, revision, pages, keyCount: values.size,
        settingCount, settingBytes, listPayloadBytes: payloadBytes - settingBytes,
        estimatedPayloadBytes: payloadBytes, otherKeys,
        localLedgerBytes: byteSize(JSON.stringify(ledger)),
        pendingParts, lists, at: Date.now(), estimateOnly: true };
    } catch (error) {
      return { ok: false, error: "cloud_audit_failed", message: safeErrorMessage(error) };
    }
  }

  async function handleAndroidSyncMessage(message) {
    const type = String(message?.type || "");
    if (!type.startsWith("DS_QOL_SYNC_")) {
      return { ok: false, error: "unknown_sync_action", message: "Unknown QoL sync action." };
    }
    switch (type) {
      case "DS_QOL_SYNC_STATUS": return status();
      case "DS_QOL_SYNC_INSPECT_CLOUD": return queued(() => inspectCloudStorageAndroid());
      case "DS_QOL_SYNC_CREATE_ACCOUNT": return queued(() => createAccount(message.meta || {}));
      case "DS_QOL_SYNC_LINK_ACCOUNT": return queued(() => linkAccount(message.code, message.meta || {}, message.initialOptions || {}));
      case "DS_QOL_SYNC_CREATE_LINK_CODE": return queued(() => createLinkCode());
      case "DS_QOL_SYNC_NOW": return queued(() => syncNowInternal({ forceFullRecovery: !!message.forceFullRecovery, explicit: true }));
      case "DS_QOL_SYNC_UPLOAD": return queued(() => manualUpload());
      case "DS_QOL_SYNC_DOWNLOAD": return queued(() => manualDownload());
      case "DS_QOL_SYNC_SET_DEVICE_PREFS": return queued(() => setDevicePrefs(message.prefs || {}));
      case "DS_QOL_SYNC_LIST_DEVICES": return queued(() => listDevices());
      case "DS_QOL_SYNC_REVOKE_DEVICE": return queued(() => revokeDevice(message.deviceId));
      case "DS_QOL_SYNC_SET_PAUSED": return queued(() => setPaused(!!message.paused));
      case "DS_QOL_SYNC_DISCONNECT_LOCAL": return queued(() => disconnectLocal());
      default: return { ok: false, error: "unknown_sync_action", message: "Unknown QoL sync action." };
    }
  }

  window.__dsQolAndroidSyncHandleMessage = handleAndroidSyncMessage;
  console.log(`[DS Android Sync] ${ANDROID_SYNC_BUILD} installed (${IS_ANDROID_OPTIONS ? "options" : "main"})`);

  if (IS_ANDROID_OPTIONS) {
    // Options has its own WebView; avoid the native relay's short timeout for
    // potentially long first downloads, backups and large list operations.
    const originalSendMessage = chrome.runtime.sendMessage.bind(chrome.runtime);
    chrome.runtime.sendMessage = function dsAndroidSyncSendMessage(message, callback) {
      const type = String(message?.type || "");
      if (!type.startsWith("DS_QOL_SYNC_")) return originalSendMessage(message, callback);
      const promise = Promise.resolve()
        .then(() => handleAndroidSyncMessage(message))
        .catch(error => ({ ok: false, error: "sync_error", message: safeErrorMessage(error) }));
      if (typeof callback === "function") promise.then(value => callback(value));
      return promise;
    };
  } else {
    chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
      if (!String(message?.type || "").startsWith("DS_QOL_SYNC_")) return false;
      handleAndroidSyncMessage(message)
        .then(sendResponse)
        .catch(error => sendResponse({ ok: false, error: "sync_error", message: safeErrorMessage(error) }));
      return true;
    });

    // The APK has no Chrome service-worker alarms. Check only in the active
    // WebView and let the upstream per-device settings/list modes decide
    // whether anything should be uploaded or downloaded.
    // One due-time timer, no service-worker emulation or background polling.
    // The Options WebView only persists preferences; the main WebView owns sync.
    let autoTimer = null;
    let autoInFlight = false;
    let autoRecheckPending = false;
    let lastAutoCheck = 0;
    let lastAutoAttempt = 0;
    let lastAutoSuccess = 0;
    let lastAutoAccount = "";
    const cancelAutoTimer = () => {
      if (autoTimer !== null) clearTimeout(autoTimer);
      autoTimer = null;
    };
    const armAutomaticSync = delay => {
      cancelAutoTimer();
      if (document.visibilityState !== "visible") return;
      autoTimer = setTimeout(() => {
        autoTimer = null;
        runAutomaticSync();
      }, Math.max(1200, delay));
    };
    const runAutomaticSync = () => {
      if (document.visibilityState !== "visible") return;
      if (autoInFlight) { autoRecheckPending = true; return; }
      autoInFlight = true;
      lastAutoCheck = Date.now();
      let nextDelay = AUTO_SYNC_FALLBACK_MS;
      queued(async () => {
        if (document.visibilityState !== "visible") return;
        const { state, auth, prefs } = await getSyncContext();
        if (document.visibilityState !== "visible") return;
        if (lastAutoAccount !== state.accountId) {
          lastAutoAccount = state.accountId;
          lastAutoAttempt = 0;
          lastAutoSuccess = 0;
        }
        if (!state.accountId || !auth.token || state.paused || state.automatic === false) return;
        if(anyListsActive(prefs)){try{await initializeSelectedLists(prefs);}catch(error){await recordFailure(error,"Saved-list reconciliation failed");return;}}
        await armAndroidListUpload();
        if (prefs.syncIntervalMinutes===0) { nextDelay=AUTO_SYNC_FALLBACK_MS; return; }
        if (["off", "manual"].includes(prefs.mode) && !anyListsActive(prefs)) return;
        const interval = prefs.syncIntervalMinutes * 60_000;
        const nowMs = Date.now();
        const backoff = await getCloudBackoff();
        if(Number(backoff.until||0)>nowMs){nextDelay=Number(backoff.until)-nowMs;return;}
        lastAutoAttempt=Math.max(lastAutoAttempt,Number(state.lastSyncAttemptAt||0));
        const last = Math.max(Number(state.lastSyncAt || 0), lastAutoSuccess);
        const remaining = last > 0 ? interval - Math.max(0, nowMs - last) : 0;
        if (remaining > 0) { nextDelay = remaining; return; }
        const quietRemaining = lastAutoAttempt > 0
          ? AUTO_SYNC_QUIET_MS - Math.max(0, nowMs - lastAutoAttempt) : 0;
        if (quietRemaining > 0) { nextDelay = quietRemaining; return; }
        lastAutoAttempt = nowMs;
        const result = await syncNowInternal();
        if (result?.ok) {
          lastAutoSuccess = Date.now();
          nextDelay = interval;
        }
      }).catch(() => {}).finally(() => {
        autoInFlight = false;
        const recheck = autoRecheckPending;
        autoRecheckPending = false;
        armAutomaticSync(recheck ? 1200 : nextDelay);
      });
    };
    // Called once when native Options closes/refreshes state. Re-read only
    // the current device preferences; a forced check never bypasses the
    // interval, account, visibility, or automatic-sync safeguards.
    window.__dsQolAndroidRecheckSyncSchedule = () => {
      if (document.visibilityState !== "visible") return;
      if (autoInFlight) { autoRecheckPending = true; return; }
      armAutomaticSync(1200);
    };
    armAutomaticSync(1800);
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState !== "visible") { cancelAutoTimer(); return; }
      armAutomaticSync(Math.max(1200, AUTO_SYNC_QUIET_MS - (Date.now() - lastAutoCheck)));
    }, { passive: true });
  }
})();
// === DS QOL ANDROID ACCOUNT SYNC HOTFIX END ===
