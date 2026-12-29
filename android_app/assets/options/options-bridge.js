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
    // Preserve the typed native conflict/quarantine result for the sync retry policy.
    const result = typeof raw === "string" ? JSON.parse(raw) : raw;
    if (result?.ok !== true || result.__dsAndroidStorageError === true) throw Object.assign(Error(result?.error || "cloud-list-write-unconfirmed"),{code:result?.error || "cloud-list-write-unconfirmed"});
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

  window.__dsAndroidOptionsMainTabMessage = sendAndroidMainTabMessage;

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
      return { full: null, lightweight: null, fullAttempted: false,
        status: "light-probe-unreachable",
        error: androidDiagnosticFailure(rawLight) };
    }
    if (lightweight && !lightweight.runtimeReady) {
      return { full: null, lightweight, fullAttempted: false, status: "runtime-initializing" };
    }

    const rawFull = await sendAndroidMainTabMessage({
      type: "DS_GET_PAGE_DIAGNOSTICS"
    });
    const full = normalizePageDiagnostics(rawFull);
    if (full?.ok === true && full.androidPartialDiagnostics !== true &&
        full.sampleKind !== "lightweight-no-dom") {
      return { full, lightweight, fullAttempted: true, status: "full-runtime-snapshot" };
    }
    return {
      full: null, lightweight, fullAttempted: true,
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
      if(["DS_BLOCKED_BOT_ADD_RECORDS","DS_BLOCKED_BOT_REMOVE_RECORDS"].includes(message?.type)){
        const work=Promise.resolve().then(()=>window.__dsQolAndroidSyncHandleMessage?.(message)).then(r=>r||{ok:false,error:"blocked-writer-unavailable"},e=>({ok:false,error:String(e?.message||e)}));
        if(typeof callback==="function")work.then(callback);
        return work;
      }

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
            // Shared support formatting expects a probe object. Android
            // performs one native relay, not a desktop browser-tab ping.
            probe: {
              tabsFound: 1, tabsPinged: 0, pingsAnswered: 0,
              lightProbesAttempted: 1, lightProbesAnswered: result?.lightweight ? 1 : 0,
              lightRuntimeAnswered: !!result?.lightweight,
              snapshotsAttempted: result?.fullAttempted ? 1 : 0,
              snapshotsAnswered: liveDiagnostics ? 1 : 0,
              sampledPausedTabs: result?.lightweight?.paused ? 1 : 0,
              source: "android-native-relay"
            },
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
  const syncForeground = () => IS_ANDROID_OPTIONS;
  const ANDROID_SYNC_BUILD = "0.2.47-android-parity-1";
  const API_BASE = "https://syncqol.drache.uk";
  const STATE_KEY = "qolSyncStateV1";
  const AUTH_KEY = "qolSyncAuthV1";
  const DEVICE_PREFS_KEY = "qolSyncDevicePrefsV1";
  const GRANULAR_PREFIX = "dsSettingV1:";
  const INDEX_KEY = "dsSettingsIndexV1";
  const MIGRATION_KEY = "dsGranularSettingsV1";
  const REVISION_KEY = "dsSettingsRevisionV1";
  const SETTINGS_BASELINE_KEY = "qolSyncSettingsBaselineV1";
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

  let activeSyncReceipt=null;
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
      lastStatus: String(source.lastStatus || "").slice(0, 80),
      lastReceipt: source.lastReceipt?.verified===true ? source.lastReceipt : null,
      lastPartialReceipt: source.lastPartialReceipt?.verified===true && source.lastPartialReceipt?.completed===false ? source.lastPartialReceipt : null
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

  // RP observations, consent and unfinished stages are device-local, never
  // ordinary Cloud Sync records (including malformed granular wrappers).
  function localRpKey(key) {
    return /^(?:dsSettingV1:)*dsqRp(?:Config|Evidence|Stage)V1:/.test(String(key || ""));
  }

  function keyAllowed(prefs, key) {
    if (localRpKey(key)) return false;
    if (/^qolPrivate(?:Scanner|ForYou|PersonaCorrections|PersonaLibrary)V1_|^dsq(?:Scanner|PrivateForYou|PersonaCorrections|PersonaLibrary|PersonaInbox|PersonaConsent|PersonaImage|PersonaAutoDevices|IdleReadConfig|SharedScannerJob|SharedScannerCommand|AndroidScanner|IdleReadStatus|ForYouUsage|IdleFavorites)/.test(String(key))) return false;
    if (parseListDataKey(key)) return true; // The list direction is checked separately.
    if (String(key).startsWith("dsq") || String(key).startsWith("qolPrivate") || !/^[A-Za-z][A-Za-z0-9_-]{0,127}$/.test(String(key)) || ["constructor","prototype"].includes(key)) return false;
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
    return { version: 1, local: src.local || {}, cloud: src.cloud || {}, lastIds: src.lastIds || {}, dirty: src.dirty || {}, due: src.due || {}, blockSeen: src.blockSeen || {}, blockProtection: src.blockProtection || null, cloudAccount: typeof src.cloudAccount==="string"?src.cloudAccount:"" };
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
      throw Object.assign(Error(`Invalid ${scope} list projection; local data retained`),{listQuarantine:scope});
    }
    const ids = scope === "openedChats" ? value : value.ids;
    if (ids.some(id=>typeof id!=="string" || !/^[0-9a-f-]{20,80}$/i.test(id.trim()))) throw Object.assign(Error(`Invalid ${scope} member; local data retained`),{listQuarantine:scope});
    if (scope === "blockedBots" && (value.names||[]).some(name=>typeof name!=="string" || !name.trim() || name.trim().length>120 || /[\x00-\x1f]/.test(name))) throw Object.assign(Error("Invalid blocked name; local data retained"),{listQuarantine:scope});
  }
  function validJournalOp(op) {
    return Array.isArray(op) && Number.isFinite(Number(op[0])) && Number(op[0]) > 0 && (op[1] === 0 || op[1] === 1);
  }
  function requireAccountedList(scope, oldIds, best) {
    const unaccounted = oldIds.filter(id => !Object.hasOwn(best,id) || !validJournalOp(best[id]));
    if (unaccounted.length) throw Object.assign(Error(`Cloud sync retained ${scope}: ${unaccounted.length} local members have no valid journal operation`),{listQuarantine:scope});
    const removed = oldIds.filter(id => best[id][1] === 0);
    requireSafeRemovalBatch(scope, oldIds.length, removed.length);
  }
  // Existing journals may already contain accidental tombstones from an older
  // client. Quarantine suspicious batches even when operations are well formed.
  function requireSafeRemovalBatch(scope, before, removed) {
    if (removed >= 25 && (removed >= 100 || removed * 5 >= before)) {
      throw Object.assign(Error(`Cloud sync quarantined ${scope}: ${removed} removals require explicit reconciliation`),{listQuarantine:scope});
    }
  }
  const cloudLedgerBaselines = new WeakMap();
  async function compareCloudStorage(expected, payload) {
    const bound=payload[LIST_LEDGER_KEY]?.cloudAccount;
    if(bound){
      const state=(await storageGet([STATE_KEY]))[STATE_KEY];
      if(state?.accountId!==bound)throw Error("Saved-list journal belongs to a different cloud account; retained locally.");
      expected={...expected,[STATE_KEY]:state};
    }
    if (!await window.__dsAndroidCloudCompareSet(expected,payload)) throw Error("Cloud list or ledger changed; retry from authoritative storage");
  }
  // Retry only an explicit native compare conflict, rebuilding from storage.
  // Transport failures, uncertain commits and quarantine are not retryable.
  async function retryCloudConflict(operation) {
    for(let attempt=0;;attempt++){
      try{return await operation();}
      catch(error){if(error?.code!=="cloud-storage-conflict"||attempt>=2)throw error;
        await new Promise(resolve=>setTimeout(resolve,80*(attempt+1)+Math.random()*60));}
    }
  }
  async function readListLedger() {
    const r = await storageGet([LIST_LEDGER_KEY]);
    const raw = r[LIST_LEDGER_KEY];
    if (raw !== undefined && (!cloudObject(raw) || raw.version !== 1 ||
        (['local','cloud','lastIds','dirty'].some(key => !cloudObject(raw[key])) || ['due','blockSeen'].some(key=>raw[key]!==undefined&&!cloudObject(raw[key]))))) {
      throw Error("Invalid Cloud Sync ledger; local data retained");
    }
    const ledger = normalizeListLedger(raw);
    const {state}=await getSyncContext();
    if(ledger.cloudAccount&&ledger.cloudAccount!==state.accountId)throw Object.assign(Error("Saved-list journal belongs to another cloud account; preserved for reconciliation."),{code:"cloud-ledger-account-mismatch"});
    if(state.accountId)ledger.cloudAccount=state.accountId;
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
    if (!await storageSet({ [DEVICE_PREFS_KEY]: next })) throw Error("Could not save sync device rules");
    const saved = await storageGet([DEVICE_PREFS_KEY]);
    if (!equalValue(saved[DEVICE_PREFS_KEY],next)) throw Error("Sync device rules write not confirmed");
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
  async function api(path, options = {}) {
    try{return await apiOnce(path,options);}
    catch(error){
      if((options.method||"GET")!=="GET"||!/^\/v1\/sync(?:\?|$)/.test(path)||error?.code!=="cloud_read_transport"||!syncForeground())throw error;
      await new Promise(resolve=>setTimeout(resolve,750));
      if(!syncForeground())throw error;
      return apiOnce(path,options);
    }
  }
  async function apiOnce(path, { method = "GET", token = "", body = null, timeoutMs = REQUEST_TIMEOUT_MS } = {}) {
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
      let response;
      try{
        response = await fetch(`${API_BASE}${path}`, {
          method, headers, body: body === null ? undefined : JSON.stringify(body),
          cache: "no-store", signal: controller.signal
        });
      }catch(error){
        if(method==="GET" && error?.name==="TypeError")throw Object.assign(Error("Cloud sync network unavailable; local changes retained"),{code:"cloud_read_transport"});
        throw error;
      }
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
      if(activeSyncReceipt&&/^\/v1\/sync(?:\?|$)/.test(path))activeSyncReceipt.networkConfirmed=true;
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
    if (first[INDEX_KEY] !== undefined && !Array.isArray(first[INDEX_KEY])) throw Error("Invalid settings index");
    const index = [...new Set((first[INDEX_KEY] || []).map(String))].sort();
    const selected = index.filter(name => !localRpKey(name) && (!prefs || keyAllowed(prefs,name)));
    const keys = selected.map(name => GRANULAR_PREFIX+name);
    const values = keys.length ? await storageGet(keys) : {};
    const after = await storageGet([INDEX_KEY, REVISION_KEY]);
    if (!equalValue(first[INDEX_KEY],after[INDEX_KEY]) || !equalValue(first[REVISION_KEY],after[REVISION_KEY]) ||
        keys.some(key => !Object.hasOwn(values,key))) throw Error("Local settings changed or could not be read; retry");
    return {settings:Object.fromEntries(selected.map(name=>[name,values[GRANULAR_PREFIX+name]])),
      index, rawIndex:first[INDEX_KEY]??null, rawRevision:first[REVISION_KEY]??null,
      localRevision:Number(first[REVISION_KEY]||0)};
  }

  function settingDiff(before, after) {
    const changes={}, deleted=[];
    for(const key of new Set([...Object.keys(before),...Object.keys(after)])) {
      if(Object.hasOwn(after,key)) {
        if(!Object.hasOwn(before,key)||!equalValue(before[key],after[key])) changes[key]=after[key];
      } else deleted.push(key);
    }
    return {changes,deleted};
  }

  function sameSettingSnapshot(a,b) {
    const diff=settingDiff(a,b);
    return !Object.keys(diff.changes).length&&!diff.deleted.length;
  }

  async function saveSettingsBaseline(context, snapshot, revision) {
    const latest=await getSyncContext();
    if(latest.state.accountId!==context.state.accountId||latest.state.deviceId!==context.state.deviceId||
       latest.auth.token!==context.auth.token||!sameAllowedKeys(latest.prefs.allowedKeys,context.prefs.allowedKeys)||
       latest.prefs.mode!==context.prefs.mode) throw Error("Settings sync identity or consent changed; retry");
    if(!await storageSet({[SETTINGS_BASELINE_KEY]:{version:1, accountId:context.state.accountId,
       deviceId:context.state.deviceId, allowedKeys:context.prefs.allowedKeys, revision, settings:snapshot.settings}}))
       throw Error("Local settings acknowledgement could not be persisted");
    await saveStatePatch({lastRevision:revision,lastLocalStorageRevision:snapshot.localRevision,
      ...(activeSyncReceipt?{}:{lastSyncAt:now()}),lastSyncAttemptAt:now(),lastError:"",lastErrorAt:0,lastStatus:"Settings reconciled"});
    await saveDevicePrefs({...latest.prefs,fullUploadNeeded:false,fullDownloadNeeded:false});
  }

  // Keep local deltas relative to the last durable, account-bound snapshot.
  // No retry rebases an unconfirmed local patch onto a new cloud revision.
  async function reconcileOrdinarySettings(context,{explicit=false,choice=null}={}) {
    const {state,auth,prefs}=context;
    const local=await currentLocalSettings(prefs);
    const stored=(await storageGet([SETTINGS_BASELINE_KEY]))[SETTINGS_BASELINE_KEY];
    const known=stored?.version===1&&stored.accountId===state.accountId&&stored.deviceId===state.deviceId&&
      sameAllowedKeys(stored.allowedKeys,prefs.allowedKeys)&&cloudObject(stored.settings)&&
      Number.isSafeInteger(stored.revision)&&stored.revision>=0;
    const canUpload=prefs.mode==="two-way"||prefs.mode==="manual"||prefs.mode==="upload-only";
    const canDownload=prefs.mode==="two-way"||prefs.mode==="manual"||prefs.mode==="download-only";
    const forceLocal=choice==="upload"&&canUpload;
    const forceRemote=choice==="download"&&canDownload;
    if(choice&&!forceLocal&&!forceRemote) throw Error("This device mode does not permit the requested direction");
    if(!known&&!forceLocal&&!forceRemote&&canUpload&&
       (local.localRevision>Number(state.lastLocalStorageRevision||0)||prefs.fullUploadNeeded))
       throw Error("Unacknowledged local settings retained. Explicitly choose Upload or Download in Settings to establish a baseline.");
    const base=known?stored.settings:local.settings;
    const full=!known||forceRemote||forceLocal||prefs.fullDownloadNeeded;
    const cloud={...base};
    const remoteTouched=new Set();
    let cursor=full?0:stored.revision, revision=cursor, complete=false;
    for(let page=0;page<40;page++) {
      const response=await api(`/v1/sync?since=${encodeURIComponent(cursor)}`,{token:auth.token});
      if(!Number.isSafeInteger(response?.revision)||response.revision<cursor||
         !cloudObject(response.changes)||!Array.isArray(response.deletedKeys))
        throw Error("Cloud settings response incomplete or invalid; retained local data");
      const filtered=filterChangesForDevice(response.changes,response.deletedKeys,prefs);
      for(const [key,value] of Object.entries(filtered.changes)) if(!parseListDataKey(key)) {cloud[key]=value;remoteTouched.add(key);}
      for(const key of filtered.deletedKeys) if(!parseListDataKey(key)) {delete cloud[key];remoteTouched.add(key);}
      revision=Math.max(revision,Number(response.revision));
      if(!response.hasMore){complete=true;break;}
      const next=Number(response.maxReturnedRevision);
      if(!Number.isSafeInteger(next)||next<=cursor)throw Error("Cloud settings pagination did not advance");
      cursor=next;
    }
    if(!complete)throw Error("Cloud settings snapshot incomplete");
    // A first snapshot must not interpret absence at the server as a deletion.
    if(full&&!known&&!forceLocal) for(const key of Object.keys(local.settings)) if(!remoteTouched.has(key)) cloud[key]=local.settings[key];
    const pending=settingDiff(base,local.settings);
    const dirty=new Set([...Object.keys(pending.changes),...pending.deleted]);
    if(forceLocal) for(const key of Object.keys(local.settings)) dirty.add(key);
    const combined=canDownload&&!forceLocal?{...cloud}:{...local.settings};
    const upload={},deleted=[];
    if(canUpload&&!forceRemote) for(const key of dirty) {
      const lv=local.settings[key],rv=cloud[key],bv=base[key];
      const bothChanged=!equalValue(rv,bv)&&!equalValue(lv,rv);
      if(bothChanged&&!forceLocal) throw Error("Conflicting local and cloud settings retained. Review and explicitly choose a direction.");
      if(Object.hasOwn(local.settings,key)) {combined[key]=lv;if(forceLocal||!equalValue(lv,rv)||!Object.hasOwn(cloud,key))upload[key]=lv;}
      else {delete combined[key];if(Object.hasOwn(cloud,key))deleted.push(key);}
    }
    const beforeCommit=await currentLocalSettings(prefs);
    if(!equalValue(beforeCommit.rawRevision,local.rawRevision)||!sameSettingSnapshot(beforeCommit.settings,local.settings))
      throw Error("Local settings changed during synchronization; retry");
    const live=await getSyncContext();
    if(live.state.accountId!==state.accountId||live.state.deviceId!==state.deviceId||live.auth.token!==auth.token||
       live.prefs.mode!==prefs.mode||!sameAllowedKeys(live.prefs.allowedKeys,prefs.allowedKeys))
      throw Error("Settings sync identity or consent changed");
    if(Object.keys(upload).length||deleted.length) {
      const result=await pushPatchBatches(upload,deleted,{baseRevision:revision,force:explicit||forceLocal});
      if(!result?.ok)return result;
      revision=Number(result.revision||revision);
    }
    const localPatch=settingDiff(local.settings,combined);
    if(Object.keys(localPatch.changes).length||localPatch.deleted.length) {
      const expected={[REVISION_KEY]:local.rawRevision,[INDEX_KEY]:local.rawIndex};
      const payload={[MIGRATION_KEY]:true};
      const index=new Set(local.index);
      for(const [key,value] of Object.entries(localPatch.changes)) {
        expected[GRANULAR_PREFIX+key]=local.settings[key]??null;
        if(value===null)throw Error("Cloud supplied an unsupported null setting; local data retained");
        payload[GRANULAR_PREFIX+key]=value;index.add(key);
      }
      for(const key of localPatch.deleted) {
        expected[GRANULAR_PREFIX+key]=local.settings[key]??null;
        payload[GRANULAR_PREFIX+key]=null;index.delete(key);
      }
      payload[INDEX_KEY]=[...index].sort();
      await compareCloudStorage(expected,payload);
    }
    const after=await currentLocalSettings(prefs);
    if(!equalValue(after.rawRevision,local.rawRevision)||!sameSettingSnapshot(after.settings,combined))
      throw Error("Local settings changed after synchronization; exact acknowledgement withheld");
    await saveSettingsBaseline(context,after,revision);
    if(activeSyncReceipt)activeSyncReceipt.settingsDownloaded+=Object.keys(localPatch.changes).length+localPatch.deleted.length;
    return {ok:true,revision};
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
      await saveStatePatch({ lastLocalStorageRevision: local.localRevision, ...(activeSyncReceipt?{}:{lastSyncAt:now()}), lastStatus: "Nothing selected to upload", lastError: "", lastErrorAt: 0 });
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
      if(needsCausalBlockedBridge(ledger))rememberBlockedParents(ledger);
      for (const [key, value] of incomingData) {
        const parsed = parseListDataKey(key);
        if (parsed && listMayDownload(prefs, parsed.scope)) ledger.cloud[key] = value;
      }
      for (const key of deletedData) delete ledger.cloud[key];
      if(needsCausalBlockedBridge(ledger))rememberBlockedParents(ledger);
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
        if(!cloudObject(result.changes)||!Array.isArray(result.deletedKeys)||!Number.isSafeInteger(result.revision)||result.revision<cursor)throw Error("Cloud list page invalid; retained local data");
        const applied = await applyRemotePayload(result.changes, result.deletedKeys, prefs, { dataOnly });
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
  // Reviewed shared QoL v0.3.38 causal operation rules; native CAS owns persistence.
  function hasCausalBlockedJournal(ledger) {
    return Object.keys(ledger?.blockSeen||{}).length>0 ||
      Object.values(ledger?.local?.blockedBots||{}).some(op=>Array.isArray(op)&&op.length>2) ||
      Object.entries(ledger?.cloud||{}).some(([k,v])=>parseListDataKey(k)?.scope==="blockedBots"&&v?.causal!=null);
  }
  function needsCausalBlockedBridge(ledger) {
    return String(window.__spicyChatQolBundledVersion||"")==="0.3.38" || hasCausalBlockedJournal(ledger);
  }
  const blockToken = op => op?.[2]?.kind === "block" && /^[a-f0-9-]{36}$/i.test(op[2].rev || "") ? op[2].rev : "legacy:" + op[0];
  const removalProof = op => op?.[1] === 0 && op[2]?.kind === "user-unblock" &&
    Array.isArray(op[2].parents) && op[2].parents.length > 0 && op[2].parents.length <= 512 &&
    op[2].parents.every(v => typeof v === "string" && /^(?:legacy:[0-9]+|[a-f0-9-]{36})$/i.test(v));
  function listOperationSets(ledger,scope) {
    const sets=Object.create(null);
    const add=(id,op)=>{
      if(!validListMember(id)||(id.startsWith("name:")&&scope!=="blockedBots"))return;
      if(!Number.isSafeInteger(Number(op?.[0]))||Number(op[0])<=0||![0,1].includes(op[1]))throw Error("Invalid cloud list operation; local data retained");
      (sets[id] ||= []).push(op);
    };
    for(const [id,op] of Object.entries(ledger.local[scope]||{}))add(id,op);
    for(const [key,snapshot] of Object.entries(ledger.cloud||{})){
      if(parseListDataKey(key)?.scope!==scope)continue;
      if(!Array.isArray(snapshot?.entries))throw Error("Invalid cloud list shard; local data retained");
      for(const [id,stamp,enabled] of snapshot.entries)add(id,[Number(stamp),enabled,snapshot.causal?.[id]]);
    }
    return sets;
  }
  function observedBlockParents(ledger,id,ops) {
    return [...new Set([...(Array.isArray(ledger.blockSeen?.[id])?ledger.blockSeen[id]:[]),...ops.filter(op=>op[1]===1).map(blockToken)])].sort();
  }
  function bestListOperations(ledger, scope) {
    const best=Object.create(null),sets=listOperationSets(ledger,scope);
    for(const [id,ops] of Object.entries(sets)){
      if(scope!=="blockedBots"){best[id]=ops.reduce(chooseListOp);continue;}
      const parents=observedBlockParents(ledger,id,ops);
      const adds=ops.filter(op=>op[1]===1);
      const removal=ops.filter(op=>removalProof(op)&&parents.length>0&&parents.every(t=>op[2].parents.includes(t))).reduce(chooseListOp,null);
      // Remove only if a verified user operation observed EVERY known block.
      // A concurrent or older-client add remains protected regardless of clock.
      best[id]=removal || adds.reduce(chooseListOp,null) || ops.reduce(chooseListOp);
    }
    return best;
  }
  function reconcileProtectedJournal(ledger,ids,value,prefs,state) {
    const scope="blockedBots", before=new Set(ledger.lastIds[scope]||[]),current=new Set(ids);
    const known=Array.isArray(ledger.lastIds[scope]),ops=ledger.local[scope]||=Object.create(null);
    const dirty=new Set(ledger.dirty[scope]||[]),sets=listOperationSets(ledger,scope),best=bestListOperations(ledger,scope);
    const seen=ledger.blockSeen||={},stats={retainedUnverified:0,verifiedUnblocks:0,retainedConcurrent:0,unaccounted:0};
    let changed=!known;
    const write=(id,enabled,meta)=>{
      const stamp=Math.max(now(),Number(best[id]?.[0]||0)+1);
      if(!Number.isSafeInteger(stamp)||stamp>now()+86400000)throw Error("Implausible blocked-list revision; local data retained");
      ops[id]=[stamp,enabled,meta];dirty.add(listShard(id));changed=true;
    };
    for(const id of new Set([...Object.keys(sets),...before,...current])){
      const parents=observedBlockParents(ledger,id,sets[id]||[]);
      if(parents.length&&!equalValue(seen[id],parents)){seen[id]=parents;changed=true;}
      if(current.has(id)){
        const intent=value?.[id];
        const explicitAdd=intent?.account===state.accountId&&intent.kind==="block-intent"&&/^[a-f0-9-]{36}$/i.test(intent.rev||"")&&ops[id]?.[2]?.rev!==intent.rev;
        if(explicitAdd||!best[id]||(!before.has(id)&&known)||(best[id][1]===0&&(!removalProof(best[id])||!known))){
          // Unknown removals or recovered local members never become unblocks.
          write(id,1,{kind:"block",rev:explicitAdd?intent.rev:randomUuid()});
          if(best[id]?.[1]===0)stats.retainedUnverified++;
        }
      }else if(before.has(id)){
        const proof=value?.[id];
        if(proof?.account===state.accountId&&removalProof([1,0,proof])&&parents.length&&parents.every(t=>proof.parents.includes(t))){
          if(!removalProof(ops[id])||!equalValue(ops[id][2].parents,proof.parents)){
            write(id,0,{kind:"user-unblock",parents:proof.parents});stats.verifiedUnblocks++;
          }
        }else if(best[id]?.[1]===0&&removalProof(best[id])&&parents.length&&parents.every(t=>best[id][2].parents.includes(t))){
          // An already applied verified remote tombstone is not a local edit.
        }else{
          // Preserve the prior membership until sync can restore it. Do not
          // turn an omitted/imported/cleaned-up record into a cloud removal.
          current.add(id);stats.retainedUnverified++;
          if(!best[id]||best[id][1]===0)write(id,1,{kind:"block",rev:randomUuid()});
        }
      }
    }
    const next=[...current].sort();
    if(!equalValue(ledger.lastIds[scope],next)){ledger.lastIds[scope]=next;changed=true;}
    ledger.dirty[scope]=[...dirty];
    if(changed&&listMayUpload(prefs,scope)&&dirty.size&&!ledger.due[scope])ledger.due[scope]=now()+androidListDelay(prefs,scope)*60000;
    if(stats.retainedUnverified||stats.verifiedUnblocks) {ledger.blockProtection={...stats,at:now()};changed=true;}
    return changed;
  }

  function rememberBlockedParents(ledger) {
    for(const [id,ops] of Object.entries(listOperationSets(ledger,"blockedBots"))){
      const parents=observedBlockParents(ledger,id,ops);
      if(parents.length)ledger.blockSeen[id]=parents;
    }
  }
  function causalBlockedEdit(ledger,before,after,selected,add,prefs,state) {
    const scope="blockedBots";
    // Seed only witnessed membership, never infer tombstones from a missing row.
    reconcileProtectedJournal(ledger,before,null,prefs,state);
    rememberBlockedParents(ledger);
    const sets=listOperationSets(ledger,scope),best=bestListOperations(ledger,scope);
    const baseline=new Set(ledger.lastIds[scope]), afterSet=new Set(after);
    const ops=ledger.local[scope],dirty=new Set(ledger.dirty[scope]||[]);
    for(const id of selected){
      if(add?!afterSet.has(id):!before.includes(id)||afterSet.has(id))continue;
      const parents=observedBlockParents(ledger,id,sets[id]||[]);
      const stamp=Math.max(now(),Number(best[id]?.[0]||0)+1);
      if(!Number.isSafeInteger(stamp)||stamp>now()+86400000)throw Error("Implausible blocked-list revision");
      if(add){
        ops[id]=[stamp,1,{kind:"block",rev:randomUuid()}];baseline.add(id);
      }else{
        if(!parents.length||parents.length>512)throw Error("Unblock history is incomplete; review before retrying");
        ops[id]=[stamp,0,{kind:"user-unblock",parents}];baseline.delete(id);
      }
      dirty.add(listShard(id));
    }
    ledger.lastIds[scope]=[...baseline].sort();ledger.dirty[scope]=[...dirty];
    rememberBlockedParents(ledger);
  }
  function causalBlockedPatch(ledger,shard,entries) {
    const operations=ledger.local.blockedBots||{};
    const safe=entries.filter(([id,,enabled])=>enabled===1||removalProof(operations[id]));
    const causal=Object.fromEntries(safe.filter(([id])=>operations[id]?.[2]).map(([id])=>[id,operations[id][2]]));
    return {version:1,scope:"blockedBots",entries:safe,causal};
  }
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
      throw Object.assign(Error("Cloud sync retained "+scope+": local removals are not journaled. Review the local list before retrying."),{listQuarantine:scope});
    }
    const recovered=[];
    for (const id of ids) {
      const op=best.get(id);
      if(op!==undefined&&!valid(op)) throw Error("Invalid "+scope+" journal operation; local data retained");
      if(known&&!before.has(id)&&op?.[1]===0) throw Object.assign(Error("Cloud sync retained "+scope+": a new local member conflicts with a recorded removal. Re-block explicitly to reconcile."),{listQuarantine:scope});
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
  const scopeQuarantines=new Map(), initQuarantines=new Set();
  async function initializeSelectedLists(prefs) { return retryCloudConflict(()=>initializeSelectedListsOnce(prefs)); }
  async function initializeSelectedListsOnce(prefs) {
    const ledger=await readListLedger();
    let modified=false;
    for(const [scope,info] of Object.entries(LIST_SOURCES)){
      if(prefs.listModes[scope]==='off'){initQuarantines.delete(scope);scopeQuarantines.delete(scope);continue;}
      try {
      const row=await storageGet([info.storage]);
      requireListShape(scope,row[info.storage],!ledger.lastIds[scope]?.length);
      if(scope==="blockedBots"&&needsCausalBlockedBridge(ledger)){
        const {state}=await getSyncContext();
        if(reconcileProtectedJournal(ledger,listIds(row[info.storage],scope),null,prefs,state))modified=true;
      }else if(reconcileListJournal(ledger,scope,listIds(row[info.storage],scope)))modified=true;
      if(initQuarantines.delete(scope))scopeQuarantines.delete(scope);
      } catch(e){if(e.listQuarantine!==scope)throw e;initQuarantines.add(scope);scopeQuarantines.set(scope,e.message);}
    }
    if(modified)await writeListLedger(ledger);
    return {ok:true};
  }

  async function recordLocalListChange(scope, value, previousValue) { return retryCloudConflict(()=>recordLocalListChangeOnce(scope, value, previousValue)); }
  async function recordLocalListChangeOnce(scope, value, previousValue) {
    const { prefs } = await getSyncContext();
    if (prefs.listModes[scope] === "off") return;
    requireListShape(scope,value);
    const mirrorKeys=scope==="blockedBots"?[`${GRANULAR_PREFIX}blockedBotIds`,`${GRANULAR_PREFIX}blockedBotNames`,INDEX_KEY]:[];
    const actual = await storageGet([LIST_SOURCES[scope].storage,...mirrorKeys]);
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
    if(scope==="blockedBots"&&needsCausalBlockedBridge(ledger)){
      const {state}=await getSyncContext();
      if(reconcileProtectedJournal(ledger,next,null,prefs,state)){
        await compareCloudStorage({[LIST_LEDGER_KEY]:JSON.parse(cloudLedgerBaselines.get(ledger)),[LIST_SOURCES[scope].storage]:actual[LIST_SOURCES[scope].storage]},{[LIST_LEDGER_KEY]:ledger});
      }
      if(listMayUpload(prefs,scope))await armAndroidListUpload();
      return;
    }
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
    // A storage-change event is not evidence that every historical missing
    // member was removed by this edit. Require the witnessed old list to
    // match the journal baseline before creating any new tombstones.
    if(removals.length){
      requireListShape(scope,previousValue);
      const observedBefore=listIds(previousValue,scope);
      if(observedBefore.length!==before.size||observedBefore.some(id=>!before.has(id))){
        throw Object.assign(Error("Cloud sync retained "+scope+": prior list differs from this edit; no removals journaled"),{listQuarantine:scope});
      }
    }
    requireSafeRemovalBatch(scope,before.size,removals.length);
    if(scope==="blockedBots"&&removals.length){
      const [idsKey,namesKey,indexKey]=mirrorKeys;
      const index=actual[indexKey];
      if(!Array.isArray(actual[idsKey])||!Array.isArray(actual[namesKey])||!Array.isArray(index)||
         !index.includes("blockedBotIds")||!index.includes("blockedBotNames")||
         JSON.stringify(listIds({ids:actual[idsKey],names:actual[namesKey]},scope))!==JSON.stringify(next)){
        throw Object.assign(Error("Blocked list mirrors disagree; removals quarantined, no tombstones written"),{listQuarantine:scope});
      }
    }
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
    const expectedSnapshot={[LIST_LEDGER_KEY]:JSON.parse(cloudLedgerBaselines.get(ledger)),[LIST_SOURCES[scope].storage]:actual[LIST_SOURCES[scope].storage]};
    if(scope==="blockedBots"&&removals.length)for(const key of mirrorKeys)expectedSnapshot[key]=actual[key]??null;
    await compareCloudStorage(expectedSnapshot,{[LIST_LEDGER_KEY]:ledger});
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

  async function mergeRemoteLists(prefs) { return retryCloudConflict(()=>mergeRemoteListsOnce(prefs)); }
  async function mergeRemoteListsOnce(prefs) {
    const ledger = await readListLedger();
    for (const [scope, info] of Object.entries(LIST_SOURCES)) {
      if (!listMayDownload(prefs, scope)||initQuarantines.has(scope)) continue;
      try {
        const causal=scope==="blockedBots"&&needsCausalBlockedBridge(ledger);
      let best = {};
      for (const [id, op] of Object.entries(ledger.local[scope] || {})) best[id] = op;
      for (const [key, snapshot] of Object.entries(ledger.cloud || {})) {
        if (parseListDataKey(key)?.scope !== scope || !Array.isArray(snapshot?.entries)) continue;
        for (const [id, timestamp, enabled] of snapshot.entries) {
          if (!validListMember(id) || (id.startsWith("name:") && scope !== "blockedBots")) continue;
          best[id] = chooseListOp(best[id], [timestamp, enabled]);
        }
      }
      if(causal)best=bestListOperations(ledger,scope);
      const data = await storageGet([info.storage]);
      const oldValue = data[info.storage];
      requireListShape(scope,oldValue,(ledger.lastIds[scope] || []).length === 0);
      const oldIds = listIds(oldValue, scope);
      if(!causal)requireAccountedList(scope,oldIds,best);
      // Never drop a mirror-only block simply because a primary projection is smaller.
      const beforeMirror = scope === "blockedBots" ? await storageGet([`${GRANULAR_PREFIX}blockedBotIds`, `${GRANULAR_PREFIX}blockedBotNames`, INDEX_KEY]) : null;
      if (beforeMirror) {
        for (const key of [`${GRANULAR_PREFIX}blockedBotIds`, `${GRANULAR_PREFIX}blockedBotNames`, INDEX_KEY]) {
          if (Object.hasOwn(beforeMirror,key) && !Array.isArray(beforeMirror[key])) throw Object.assign(Error("Invalid blocked mirror or settings index; local data retained"),{listQuarantine:scope});
        }
        const mirrored = listIds({ids:beforeMirror[`${GRANULAR_PREFIX}blockedBotIds`],names:beforeMirror[`${GRANULAR_PREFIX}blockedBotNames`]},scope);
        if(!causal)requireAccountedList(scope,[...new Set([...oldIds,...mirrored])],best);
      }
      scopeQuarantines.delete(scope);
      let nextIds = Object.keys(best).filter(id => validJournalOp(best[id]) && best[id][1] === 1).sort();
      if(causal){
        const mirrorIds=listIds({ids:beforeMirror[`${GRANULAR_PREFIX}blockedBotIds`],names:beforeMirror[`${GRANULAR_PREFIX}blockedBotNames`]},scope);
        const protectedIds=new Set([...oldIds,...mirrorIds,...(ledger.lastIds[scope]||[])]);
        const safe=new Set(nextIds),sets=listOperationSets(ledger,scope);
        let retained=0,verified=0,concurrent=0,unaccounted=0;
        for(const id of protectedIds){
          const all=sets[id]||[],op=best[id],parents=observedBlockParents(ledger,id,all);
          if(removalProof(op)&&parents.length&&parents.every(t=>op[2].parents.includes(t))){verified++;continue;}
          safe.add(id);
          if(!op)unaccounted++;
          if(all.some(v=>v[1]===0)){retained++;if(all.some(removalProof))concurrent++;}
        }
        nextIds=[...safe].sort();
        const nextSet=new Set(nextIds);
        requireSafeRemovalBatch(scope,protectedIds.size,[...protectedIds].filter(id=>!nextSet.has(id)).length);
        const protection={retainedUnverified:retained,retainedConcurrent:concurrent,verifiedUnblocks:verified,unaccounted};
        if(Object.entries(protection).some(([k,v])=>ledger.blockProtection?.[k]!==v))ledger.blockProtection={...protection,at:now()};
        if(activeSyncReceipt)activeSyncReceipt.blockProtection=ledger.blockProtection;
      }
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
        const verified = await storageGet(Object.keys(payload));
        requireListShape(scope,verified[info.storage]);
        if(!Object.entries(payload).every(([key,value])=>equalValue(verified[key],value)))throw Error(`Could not verify merged ${scope} list and journal`);
        if(activeSyncReceipt){
          const prior=new Set(oldIds),next=new Set(nextIds);
          activeSyncReceipt.downloaded[scope]={added:nextIds.filter(id=>!prior.has(id)).length,removed:oldIds.filter(id=>!next.has(id)).length};
        }
        if (removed.length) await rememberRemoteUnblocks(removed);
      } catch (error) {
        expectedListWrites.delete(scope);
        if(error?.code==="cloud-list-quarantined")throw Object.assign(Error("Native "+scope+" removal quarantine; local data retained"),{listQuarantine:scope});
        throw error;
      }
      } catch(e){if(e.listQuarantine!==scope)throw e;scopeQuarantines.set(scope,e.message);}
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
  async function syncListData(options={}) { return retryCloudConflict(()=>syncListDataOnce(options)); }
  async function syncListDataOnce({ explicit = false, uploadDueOnly = false } = {}) {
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
        return {ok:true,lists:0,skipped:true,reason:"no-local-list-changes",quarantined:Object.fromEntries(scopeQuarantines)};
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
      if (initQuarantines.has(scope)) continue;
      const causal=scope==="blockedBots"&&needsCausalBlockedBridge(ledger);
      // Upload-only scopes never run mergeRemoteLists; revalidate their
      // native state below rather than permanently retaining a stale error.
      if (!listMayDownload(prefs,scope)) scopeQuarantines.delete(scope);
      if (scopeQuarantines.has(scope)) continue;
      if (!listMayUpload(prefs, scope) || (!explicit && androidListDue(ledger,prefs,scope)>Date.now())) continue;
      const dirty = [...new Set(ledger.dirty[scope] || [])].sort((a,b) => a-b);
      if (dirty.length) {
        const current = await storageGet([LIST_SOURCES[scope].storage]);
        const value = current[LIST_SOURCES[scope].storage];
        try {requireListShape(scope,value,(ledger.lastIds[scope]||[]).length===0);}catch(e){if(e.listQuarantine!==scope)throw e;scopeQuarantines.set(scope,e.message);continue;}
        if (JSON.stringify(listIds(value,scope)) !== JSON.stringify(ledger.lastIds[scope]||[])) { scopeQuarantines.set(scope,`Cloud ${scope} changed since journal; upload quarantined`); continue; }
        if(scope==="blockedBots"){
          const mirrors=await storageGet([`${GRANULAR_PREFIX}blockedBotIds`,`${GRANULAR_PREFIX}blockedBotNames`,INDEX_KEY]);
          const ids=mirrors[`${GRANULAR_PREFIX}blockedBotIds`],names=mirrors[`${GRANULAR_PREFIX}blockedBotNames`],index=mirrors[INDEX_KEY];
          if(!Array.isArray(ids)||!Array.isArray(names)||!Array.isArray(index)||!index.includes("blockedBotIds")||!index.includes("blockedBotNames")||
              JSON.stringify(listIds({ids,names},scope))!==JSON.stringify(listIds(value,scope))){
            scopeQuarantines.set(scope,"Blocked list mirrors disagree; upload quarantined");continue;
          }
        }
        const operations = Object.entries(ledger.local[scope]||{});
        // A renderer restart must not forget a previous download quarantine.
        // Re-evaluate known cloud tombstones before publishing a two-way scope.
        if(listMayDownload(prefs,scope)){
          const best=Object.fromEntries(operations);
          for(const [key,snapshot] of Object.entries(ledger.cloud||{})){
            if(parseListDataKey(key)?.scope!==scope||!Array.isArray(snapshot?.entries))continue;
            for(const [id,stamp,enabled] of snapshot.entries){
              if(validListMember(id)&&validJournalOp([stamp,enabled]))best[id]=chooseListOp(best[id],[stamp,enabled]);
            }
          }
          try{requireAccountedList(scope,listIds(value,scope),causal?bestListOperations(ledger,scope):best);}
          catch(e){if(e.listQuarantine!==scope)throw e;scopeQuarantines.set(scope,e.message);continue;}
        }
        if (operations.some(([,op])=>!validJournalOp(op))) {scopeQuarantines.set(scope,`Invalid ${scope} journal operation; local data retained`);continue;}
        const dirtySet = new Set(dirty);
        try {requireSafeRemovalBatch(scope,operations.length,operations.filter(([id,op])=>dirtySet.has(listShard(id))&&op[1]===0&&(!causal||removalProof(op))).length);}catch(e){if(e.listQuarantine!==scope)throw e;scopeQuarantines.set(scope,e.message);continue;}
      }
      for (const shard of dirty) {
        const entries = Object.entries(ledger.local[scope] || {})
          .filter(([id]) => listShard(id) === shard)
          .map(([id, op]) => [id, Number(op[0]) || 1, Number(op[1]) === 1 ? 1 : 0]);
        const key = listDataKey(scope, state.deviceId, shard);
        const patch = { [key]: causal?causalBlockedPatch(ledger,shard,entries):{ version: 1, scope, entries } };
        let result = await pushPatch(patch, [], { force: true, baseRevision: revision });
        if (result?.conflict) {
          if(causal&&(!Array.isArray(result.conflictKeys)||!result.conflictKeys.length||result.conflictKeys.includes(key))){scopeQuarantines.set(scope,"Cloud shard changed; pending operations retained");break;}
          const latest = await observeRemoteRevision({persist:false});
          if (!latest?.ok) return latest;
          revision = latest.revision;
          result = await pushPatch(patch, [], { force: true, baseRevision: revision });
        }
        if(causal&&result?.conflict){scopeQuarantines.set(scope,"Cloud shard changed; pending operations retained");break;}
        if (!result?.ok) return result;
        if(result.filtered)throw Error("Saved-list upload was filtered; pending shard retained");
        revision = Number(result.revision || revision);
        applied++;
        ledger.dirty[scope] = (ledger.dirty[scope] || []).filter(value => value !== shard);
        await writeListLedger(ledger); // checkpoint each successful shard
        if(activeSyncReceipt){const counts=activeSyncReceipt.uploaded[scope]||{parts:0,records:0};counts.parts++;counts.records+=patch[key].entries.length;activeSyncReceipt.uploaded[scope]=counts;}
      }
    }
    await saveStatePatch({ lastStatus: scopeQuarantines.size ? [...scopeQuarantines.values()].join("; ") : applied ? `Synced ${applied} saved-list part${applied === 1 ? "" : "s"}` : "Saved lists up to date" });
    pendingListSources.clear();
    return { ok: true, lists: applied, revision, quarantined:Object.fromEntries(scopeQuarantines) };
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
    return reconcileOrdinarySettings(await getSyncContext(),{explicit:true,choice:"upload"});
  }

  async function manualDownload() {
    return reconcileOrdinarySettings(await getSyncContext(),{explicit:true,choice:"download"});
  }

  async function syncNowInternal(options={}) {
    const receipt={at:0,downloaded:{},uploaded:{},localTotals:{},settingsDownloaded:0,verified:true};
    activeSyncReceipt=receipt;
    try{
      const before=await getSyncContext(),result=await syncNowCore(options);
      if(!result?.ok)return result;
      const partial=Object.keys(result.quarantined||{}).length>0;
      if(!receipt.networkConfirmed)return partial
        ? {...result,ok:false,partial:true,message:"Saved-list reconciliation required; no cloud operation confirmed."}
        : {...result,skipped:true,reason:"no_cloud_operation"};
      delete receipt.networkConfirmed;
      const values=await storageGet(LIST_NAMES.map(scope=>LIST_SOURCES[scope].storage));
      for(const scope of LIST_NAMES){const key=LIST_SOURCES[scope].storage;if(Object.hasOwn(values,key))requireListShape(scope,values[key]);receipt.localTotals[scope]=listIds(values[key],scope).length;}
      const after=await getSyncContext();
      if(after.state.accountId!==before.state.accountId||after.state.deviceId!==before.state.deviceId||after.auth.token!==before.auth.token)throw Error("Sync account changed; receipt withheld");
      receipt.at=now();
      if(partial){
        const partialReceipt={...receipt,completed:false,quarantined:Object.keys(result.quarantined)};
        await saveStatePatch({lastPartialReceipt:partialReceipt,lastSyncAttemptAt:receipt.at,lastStatus:"Sync partial; saved-list quarantine remains"});
        const saved=await storageGet([STATE_KEY]);
        if(!equalValue(saved[STATE_KEY]?.lastPartialReceipt,partialReceipt))throw Error("Partial sync receipt storage could not be verified");
        return {...result,ok:false,partial:true,partialReceipt,message:"Saved-list removals quarantined; unrelated successful operations retained."};
      }
      await saveStatePatch({lastReceipt:receipt,lastPartialReceipt:null,lastSyncAt:receipt.at,lastSyncAttemptAt:receipt.at,lastError:"",lastErrorAt:0});
      const saved=await storageGet([STATE_KEY]);if(!equalValue(saved[STATE_KEY]?.lastReceipt,receipt))throw Error("Cloud sync receipt storage could not be verified");
      return {...result,receipt};
    }catch(error){return recordFailure(error,"Saved-list or settings sync failed");}
    finally{activeSyncReceipt=null;}
  }
  async function syncNowCore({ explicit = false } = {}) {
    const context=await getSyncContext(),{state,auth,prefs}=context;
    if(!state.accountId||!auth.token)return {ok:false,error:"not_linked",message:"This device is not linked to a QoL account."};
    if(state.paused&&!explicit)return {ok:false,error:"paused",message:"Automatic sync is paused on this device."};
    if(!explicit&&prefs.syncIntervalMinutes===0)return syncListData({uploadDueOnly:true});
    let ordinary={ok:true};
    if(prefs.mode!=="off"&&(prefs.mode!=="manual"||explicit)) {
      try {ordinary=await reconcileOrdinarySettings(context,{explicit});}
      catch(error){ordinary=await recordFailure(error,"Settings reconciliation requires attention");}
    }
    let lists;
    try{lists=await syncListData({explicit});}
    catch(error){if(error?.code!=="cloud-ledger-account-mismatch")throw error;lists={ok:true,quarantined:Object.fromEntries(LIST_NAMES.filter(name=>prefs.listModes[name]!=="off").map(name=>[name,error.message]))};}
    return ordinary?.ok?lists:ordinary;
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
        lastListRevision:0,lastReceipt:null,lastPartialReceipt:null,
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
      const pushed = await reconcileOrdinarySettings(await getSyncContext(),{explicit:true,choice:"upload"});
      if (!pushed?.ok) {
        return {
          ok: true,
          accountId: state.accountId,
          deviceId: state.deviceId,
          initialSyncOk: false,
          sync: pushed
        };
      }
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
        lastListRevision:0,lastReceipt:null,lastPartialReceipt:null,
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
      if (context.prefs.mode === "download-only") firstSync = await reconcileOrdinarySettings(context,{explicit:true,choice:"download"});
      if (context.prefs.listModes.blockedBots === "two-way" && firstSync?.ok) {
        firstSync = await syncListData({ explicit: true });
      }
      const local = await storageGet([REVISION_KEY]);
      if(firstSync?.ok && context.prefs.mode==="download-only") await saveStatePatch({ lastLocalStorageRevision: Number(local[REVISION_KEY] || 0) || 0 });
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
    if(current.accountId){
      const raw=(await storageGet([LIST_LEDGER_KEY]))[LIST_LEDGER_KEY];
      if(raw&&!raw.cloudAccount){const ledger=await readListLedger();await writeListLedger(ledger);}
    }
    const next = {
      ...current,
      deviceId: randomUuid(),
      deviceCreatedAt: now(),
      accountId: "",
      linkedAt: 0,
      automatic: true,
      paused: false,
      lastRevision: 0,
      lastListRevision: 0,
      lastReceipt: null,
      lastPartialReceipt: null,
      lastSyncAt: 0,
      lastSyncAttemptAt: 0,
      lastLocalStorageRevision: 0,
      lastError: "",
      lastErrorAt: 0,
      lastStatus: "Not linked"
    };
    await storageRemove([AUTH_KEY, DEVICE_PREFS_KEY, SETTINGS_BASELINE_KEY]);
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

  function schedulePatchPush() {
    clearTimeout(pushTimer);
    pushTimer=setTimeout(()=>{
      pushTimer=null;
      pendingLocalPatch.clear();pendingLocalDeleted.clear();
      queued(async()=>{
        const {state,prefs}=await getSyncContext();
        if(state.paused||!canAutoUpload(prefs)||prefs.syncIntervalMinutes===0)return;
        await syncNowInternal();
      }).catch(()=>{});
    },650);
  }

  if (!IS_ANDROID_OPTIONS) chrome.storage.onChanged.addListener((changes, areaName) => {
    if (areaName !== "local") return;

    let localRevision = Number(changes?.[REVISION_KEY]?.newValue || 0) || 0;
    let sawLocalSettingChange = false;

    for (const [storageKey, change] of Object.entries(changes || {})) {
      if (!storageKey.startsWith(GRANULAR_PREFIX)) continue;
      const settingKey = storageKey.slice(GRANULAR_PREFIX.length);
      if (!settingKey || localRpKey(settingKey)) continue;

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
      if (changes?.[info.storage]) queued(async()=>{try{await recordLocalListChange(scope,changes[info.storage].newValue,changes[info.storage].oldValue);}catch(error){await recordFailure(error,"Saved-list change not journaled");}}).catch(()=>{});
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
      const localKeys = [...NAMES, DEVICE_PREFS_KEY, LIST_LEDGER_KEY, REVISION_KEY, GRANULAR_PREFIX+"blockedBotIds",GRANULAR_PREFIX+"blockedBotNames"];
      const local = await storageGet(localKeys);
      const latestAuditContext=await getStateAndAuth();
      if(latestAuditContext.state.accountId!==state.accountId||latestAuditContext.state.deviceId!==state.deviceId||
        latestAuditContext.auth.token!==auth.token)throw Error("Sync account or device changed during audit; retry.");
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
        const own=Object.entries(ledger.local?.[scope]||{}), dirty=new Set(ledger.dirty?.[scope]||[]);
        summary.localJournalMembers=own.length;
        summary.localTombstones=own.filter(([,op])=>op?.[1]===0).length;
        summary.pendingRemovals=own.filter(([id,op])=>dirty.has(listShard(id))&&op?.[1]===0).length;
        summary.pendingAdditions=own.filter(([id,op])=>dirty.has(listShard(id))&&op?.[1]===1).length;
        summary.lastObservedMembers=ledger.lastIds?.[scope]?.length??null;
        const merged=new Map(best[scope]);
        for(const [id,op] of own)if(validJournalOp(op))merged.set(id,chooseListOp(merged.get(id),op));
        const actualIds=new Set(listIds(localValue,scope)), localOps=new Map(own);
        summary.primaryMembers=actualIds.size;
        if(scope==="blockedBots"){
          const mirrorIds=new Set(listIds({ids:local[GRANULAR_PREFIX+"blockedBotIds"],names:local[GRANULAR_PREFIX+"blockedBotNames"]},scope));
          summary.mirrorMembers=mirrorIds.size;
          summary.mirrorOnly=[...mirrorIds].filter(id=>!actualIds.has(id)).length;
          summary.primaryOnly=[...actualIds].filter(id=>!mirrorIds.has(id)).length;
          summary.mirrorPresent=Array.isArray(local[GRANULAR_PREFIX+"blockedBotIds"])&&Array.isArray(local[GRANULAR_PREFIX+"blockedBotNames"]);
          for(const id of mirrorIds)actualIds.add(id);
        }
        const proposed=[...actualIds].filter(id=>merged.get(id)?.[1]===0);
        summary.proposedRemovals=proposed.length;
        summary.remoteOnlyTombstones=proposed.filter(id=>best[scope].get(id)?.[1]===0&&localOps.get(id)?.[1]!==0).length;
        summary.localOnlyTombstones=proposed.filter(id=>localOps.get(id)?.[1]===0&&best[scope].get(id)?.[1]!==0).length;
        summary.bothTombstones=proposed.filter(id=>localOps.get(id)?.[1]===0&&best[scope].get(id)?.[1]===0).length;
        summary.localJournalMissing=[...actualIds].filter(id=>!validJournalOp(localOps.get(id))).length;
        summary.localJournalMissingFromList=(ledger.lastIds?.[scope]||[]).filter(id=>!actualIds.has(id)).length;
        summary.unaccountedLocal=[...actualIds].filter(id=>!validJournalOp(merged.get(id))).length;
        summary.cloudOnlyAdditions=[...merged].filter(([id,op])=>op?.[1]===1&&!actualIds.has(id)).length;
        summary.quarantine=scopeQuarantines.get(scope)||null;
        if(!summary.quarantine)try{requireSafeRemovalBatch(scope,actualIds.size,summary.proposedRemovals);}catch(e){summary.quarantine=e.message;}
        pendingParts += summary.pendingParts;
      }
      return { ok: true, revision, pages, keyCount: values.size,
        settingCount, settingBytes, listPayloadBytes: payloadBytes - settingBytes,
        estimatedPayloadBytes: payloadBytes, otherKeys,
        localLedgerBytes: byteSize(JSON.stringify(ledger)),
        pendingParts, lists, at: Date.now(), estimateOnly: true,
        localStorageRevision:Number(local[REVISION_KEY]||0), lastLocalStorageRevision:state.lastLocalStorageRevision,
        lastSettingsRevision:state.lastRevision,lastListRevision:state.lastListRevision };
    } catch (error) {
      return { ok: false, error: "cloud_audit_failed", message: safeErrorMessage(error) };
    }
  }

  const SCANNER_SYNC_CONFIG = "dsqScannerSyncConfigV1";
  const SCANNER_SYNC_STATUS = "dsqScannerSyncStatusV1";
  const SCANNER_SYNC_CACHE = "dsqScannerCloudCacheV1";
  const SCANNER_SCAN_CONFIG = "dsqIdleReadConfigV1";
  const SCANNER_JOB = "dsqSharedScannerJobV2";
  const SCANNER_RECEIPT = "dsqScannerVerifiedSessionV1";
  const SCANNER_ROLES = ["local","off","producer","receiver","both"];
  const scannerUpload = c => c?.role === "producer" || c?.role === "both";
  const scannerDownload = c => c?.role === "receiver" || c?.role === "both";
  const scannerSharing = c => scannerUpload(c) || scannerDownload(c);
  const scannerScope = k => typeof k === "string" && /^[a-f0-9]{64}$/.test(k);
  const scannerConfigMatches = (c,state) => scannerSharing(c) && scannerScope(c.scope) && c.cloudAccount===state.accountId && c.deviceId===state.deviceId;
  // Android uses the active native account, not the QoL cloud account.
  const strictStorageGet=storageGet;
  const cloudProviderSelected=async()=> (await storageGet(["dsGithubBackupPrefsV1"])).dsGithubBackupPrefsV1?.provider!=="github";
  const getBackoff=getCloudBackoff;
  let optionsVerifiedAccount=null;
  let optionsAccountProbe=null, optionsProbeRetryAt=0;
  async function verifiedScannerAccount(explicit=false){
    if(IS_ANDROID_OPTIONS){
      // A receipt is display-only; vault operations recheck the live account.
      if(!explicit){if(optionsVerifiedAccount&&Date.now()-optionsVerifiedAccount.checkedAt<55000)return optionsVerifiedAccount;throw Error("Verify native account first.");}
      if(optionsAccountProbe)return optionsAccountProbe;
      optionsAccountProbe=readVerifiedScannerAccount(true).finally(()=>{optionsAccountProbe=null;});
      return optionsAccountProbe;
    }
    return readVerifiedScannerAccount(explicit);
  }
  async function sendAndroidMainTabMessage(message) {
    const relay=window.__dsAndroidOptionsMainTabMessage;
    if(typeof relay!=="function")throw Error("Android main-tab bridge unavailable; reopen Options.");
    const raw=await relay(message);
    return typeof raw==="string"?JSON.parse(raw):raw;
  }
  async function readVerifiedScannerAccount(explicit){
    let id,label="SpicyChat account";
    if(IS_ANDROID_OPTIONS){
      const r=await sendAndroidMainTabMessage({type:"DSQ_ANDROID_VERIFY_ACCOUNT"});
      if(!r?.ok)throw Error(r?.error||"Native SpicyChat account verification unavailable. Check that the active page is signed in.");
      id=r.id;label=String(r.username||label).slice(0,80);
    }else{
      const DS=window.DragonScriptQoL;
      id=await DS?.readPersonaHistoryAccount?.({cachedOnly:!explicit});
      if(!id)throw Error("Native SpicyChat account not verified.");
    }
    if(typeof id!=="string"||!id||id.length>160||/[\s\x00-\x1f\x7f]/.test(id))throw Error("Invalid native account.");
    const canonical=scannerUuid(id)?id.toLowerCase():id;
    const key=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode("dsq-your-stats-native-account-v1:"+canonical))),b=>b.toString(16).padStart(2,"0")).join("");
    const result={key,label,checkedAt:Date.now()};if(IS_ANDROID_OPTIONS)optionsVerifiedAccount=result;return result;
  }
  async function requireScannerScope(scope,explicit=false){
    if(!syncForeground()||window.top!==window||!scannerScope(scope)||(await verifiedScannerAccount(explicit)).key!==scope)throw Error("Verified native account changed; existing data retained.");
  }
  async function nativeVaultRequest(action,params={}){
    const token=String(window.__spicyChatQolAndroidDocumentToken||"");
    const r=await window.flutter_inappwebview.callHandler("androidPrivateSyncVault",JSON.stringify({action,...params}),token);
    if(r?.ok!==true)throw Error("Private encryption vault unavailable or key invalid.");
    return r;
  }
  // Separate encrypted scanner projection. One atomic patch: manifest + up to 19 encrypted chunks.
  // Ordinary sync must never project these ciphertext records into settings.
  async function privateScannerTransport(message,sender,internal=false){
    if(!internal){if(IS_ANDROID_OPTIONS)throw Error('Private transport requires the main WebView.');await requireScannerScope(String(message.scope||''),true);}
    const scope=String(message.scope||'');
    if(!internal){const preset=(await strictStorageGet([SCANNER_SYNC_CONFIG]))[SCANNER_SYNC_CONFIG];if(!scannerConfigMatches(preset,(await getSyncContext()).state)||preset.scope!==scope||["write","write-shards","convert-format"].includes(message.action)&&!scannerUpload(preset)||["read","read-decoded"].includes(message.action)&&!scannerSharing(preset))throw Error("This device's scanner preset does not allow that transfer. Change it in Account & Sync.");}
    if(!/^[a-f0-9]{64}$/.test(scope))throw Error('Invalid private account scope.');
    const {state,auth}=await getSyncContext();
    if(!state.accountId||!auth.token||state.paused||!await cloudProviderSelected())throw Error('Link and unpause QoL Cloud Sync first.');
    const manual=!internal&&["read-decoded","write-shards","convert-format"].includes(message.action);
    let legacyRecovery=false;
    const verifyManual=async()=>{
      await requireScannerScope(scope,false);
      const latest=await getSyncContext(),d=await strictStorageGet([SCANNER_SYNC_CONFIG,SCANNER_RECEIPT,privateFyConsentKey(scope)]);
      const preset=d[SCANNER_SYNC_CONFIG];
      if(latest.state.accountId!==state.accountId||latest.state.deviceId!==state.deviceId||latest.auth.token!==auth.token||latest.state.paused||!await cloudProviderSelected()||!scannerConfigMatches(preset,latest.state)||preset.scope!==scope||d[SCANNER_RECEIPT]?.key!==scope||d[privateFyConsentKey(scope)]!==true||(!["read","read-decoded"].includes(message.action)&&!scannerUpload(preset)))throw Error("Account, scanner permission or private transfer consent changed.");
    };
    const corrections=internal&&message.kind==='personaCorrections';
    const library=internal&&message.kind==='personaLibrary';
    const cacheKey=library?'dsqPersonaLibraryCloudCacheV1':corrections?'dsqPersonaCorrectionsCloudCacheV1':SCANNER_SYNC_CACHE;
    const key=(library?'qolPrivatePersonaLibraryV1_':corrections?'qolPrivatePersonaCorrectionsV1_':'qolPrivateScannerV1_')+scope,chunkKey=i=>key+'_'+i;
    const validManifest=v=>v&&((corrections&&v.version===2||!corrections&&!library&&[2,3].includes(v.version))?shardShape(v):v.version===1&&/^[a-f0-9-]{36}$/.test(v.id||'')&&Number.isInteger(v.count)&&v.count>=1&&v.count<=19&&/^[A-Za-z0-9+/=]{24}$/.test(v.salt||''));
    const validChunk=v=>v&&/^[A-Za-z0-9+/=]{16}$/.test(v.iv||'')&&typeof v.cipher==='string'&&v.cipher.length<=48000&&/^[A-Za-z0-9+/=]+$/.test(v.cipher);
    // A scope/device/account-bound ciphertext cache makes a receiver's periodic
    // checks incremental, never a repeated download of the full cloud account.
    const libraryConsent=async()=>{if(!library)return;const k='dsqPersonaConsentV1:'+scope,opt=(await strictStorageGet([k]))[k];if(!opt||opt.deviceId!==state.deviceId||opt.cloudAccount!==state.accountId||message.addingAvatars&&opt.avatars!==true)throw Error('Private Persona sync consent changed.');};
    await libraryConsent();
    const cache=(await strictStorageGet([cacheKey]))[cacheKey];
    const bound=cache?.scope===scope&&cache.cloudAccount===state.accountId&&cache.deviceId===state.deviceId&&Number.isSafeInteger(cache.revision)&&cache.revision>=0;
    let cursor=bound?cache.revision:0,revision=0,complete=false,values=bound?{...cache.values}:{};
    for(let page=0;page<40;page++){
      const r=await api('/v1/sync?since='+cursor,{token:auth.token});revision=Number(r.revision);
      if(revision<cursor){cursor=0;values={};continue;}
      for(const [k,v] of Object.entries(r.changes||{}))if(k===key||k.startsWith(key+'_'))values[k]=v;
      for(const k of r.deletedKeys||[])delete values[k];
      if(!r.hasMore){complete=true;break;}
      const next=Number(r.maxReturnedRevision);if(!Number.isFinite(next)||next<=cursor)throw Error('Incomplete scanner cloud read.');cursor=next;
    }
    if(!complete)throw Error('Scanner cloud read exceeded page limit.');
    await requireScannerScope(scope,false);
    const fresh=await getSyncContext();if(fresh.state.accountId!==state.accountId||fresh.state.deviceId!==state.deviceId||fresh.auth.token!==auth.token)throw Error('Sync account changed.');
    const manifest=values[key]??null;
    if(manifest&&!validManifest(manifest))throw Error('Unknown encrypted scanner snapshot.');
    const currentChunks=manifest?Array.from({length:manifest.count},(_,i)=>values[chunkKey(i)]):[];
    if(currentChunks.some(c=>!validChunk(c)))throw Error('Incomplete encrypted scanner snapshot. Nothing imported.');
    await libraryConsent();
    if(!await storageSet({[cacheKey]:{scope,cloudAccount:state.accountId,deviceId:state.deviceId,revision,values}}))throw Error('Could not retain encrypted scanner cache.');
    if(message.action==='read')return {ok:true,manifest,chunks:currentChunks};
    if(manual){
      await verifyManual();
      if(!equalValue(manifest,message.expected))throw Error("Scanner snapshot changed; retry.");
      const base=manualPrivatePassphrase(message.passphrase),remote={manifest,chunks:currentChunks};
      if(message.action==="read-decoded"){
        if(![2,3].includes(manifest?.version))throw Error("Incremental scanner snapshot unavailable.");
        const decoded=await scannerDecrypt(scope,remote,base);
        await verifyManual();return {ok:true,decoded:scannerCausalPayload(decoded)};
      }
      if(message.action==="convert-format"){
        if(manifest?.version===3)throw Error("Causal scanner history cannot be replaced or downgraded; use automatic reconciliation.");
        if(!manifest||!["legacy","incremental"].includes(message.format))throw Error("Scanner snapshot or conversion format is invalid.");
        const decoded=await scannerDecrypt(scope,remote,base);
        await verifyManual();
        if((message.format==="incremental")===(manifest.version===2))return {ok:true,unchanged:true};
        legacyRecovery=message.format==="legacy";
        const encrypted=legacyRecovery?await scannerEncrypt(scope,decoded,base):await shardEncrypt(scope,decoded,base,"scanner",remote);
        message={...message,action:"write",...encrypted};
      }else{
        if(manifest?.version===3)throw Error("Use automatic scanner reconciliation for causal records.");
        if(manifest)await scannerDecrypt(scope,remote,base);
        const encrypted=await shardEncrypt(scope,scannerValidate(scope,message.snapshot),base,"scanner",remote);
        message={...message,action:"write",...encrypted};
      }
      await verifyManual();
    }
    const next=message.manifest,chunks=message.chunks;
    if(message.action!=='write'||!validManifest(next)||!Array.isArray(chunks)||chunks.length!==next.count||chunks.some(c=>!validChunk(c))||!equalValue(manifest,message.expected)||(!corrections&&!library&&manifest?.version===3&&next.version!==3||corrections&&manifest?.version===2&&next.version!==2||!corrections&&!library&&manifest?.version===2&&next.version===1&&!legacyRecovery)||(!internal&&next.version===3))throw Error('Scanner snapshot changed or is invalid; retry.');
    const latest=await getSyncContext();
    if(latest.state.accountId!==state.accountId||latest.state.deviceId!==state.deviceId||latest.auth.token!==auth.token||latest.state.paused||!await cloudProviderSelected())throw Error('Sync account changed.');
    const changes={[key]:next};chunks.forEach((v,i)=>{if(!equalValue(v,currentChunks[i]))changes[chunkKey(i)]=v;});
    const deletedKeys=Array.from({length:Math.max(0,(manifest?.count||0)-next.count)},(_,i)=>chunkKey(next.count+i));
    // Combined changed/deleted keys remain at most 20. Revision protects against concurrent writes.
    {await requireScannerScope(scope,false);const current=(await strictStorageGet([SCANNER_SYNC_CONFIG]))[SCANNER_SYNC_CONFIG];if(!scannerConfigMatches(current,latest.state)||!scannerUpload(current)||current.scope!==scope||corrections&&current.personaCorrections!==true)throw Error('Scanner upload consent or device role changed.');}
    await libraryConsent();
    if(manual)await verifyManual();
    await api('/v1/sync',{method:'POST',token:auth.token,body:{changes,deletedKeys,baseRevision:revision}});
    // Leave the old cache revision intact; the next incremental read observes the acknowledged patch.
    return {ok:true};
  }

  // Automated private scanner sharing is independent of ordinary settings/list directions.
  // Android persists the passphrase sealed by a non-exportable Android Keystore key.
  // Keys and persisted passphrases are never returned to JavaScript or uploaded.
  const scannerVaultId=(c)=>JSON.stringify([c.cloudAccount,c.deviceId,c.scope]);
  async function scannerVault(action,id,value){
    if(action==="put"){await nativeVaultRequest("put",{id,password:value.password});return;}
    const r=await nativeVaultRequest(action,{id});
    return action==="get"&&r.present?{id,extractable:false}:null;
  }
  const scannerB64=v=>btoa(Array.from(v,b=>String.fromCharCode(b)).join(""));
  const scannerUn64=v=>Uint8Array.from(atob(v),c=>c.charCodeAt(0));
  const scannerDerive=async(base,salt)=>base.id?{id:base.id,salt:scannerB64(salt)}:crypto.subtle.deriveKey({name:"PBKDF2",salt,iterations:600000,hash:"SHA-256"},await crypto.subtle.importKey("raw",new TextEncoder().encode(base.password),"PBKDF2",false,["deriveKey"]),{name:"AES-GCM",length:256},false,["encrypt","decrypt"]);
  async function privateCrypto(operation,key,iv,aad,bytes){
    if(!key.id)return new Uint8Array(await crypto.subtle[operation]({name:"AES-GCM",iv,additionalData:aad},key,bytes));
    const r=await nativeVaultRequest(operation,{id:key.id,salt:key.salt,iv:scannerB64(iv),aad:scannerB64(aad),data:scannerB64(bytes)});
    return scannerUn64(r.data);
  }
  const scannerAAD=(scope,id,i,n,kind="scanner")=>new TextEncoder().encode((kind==="personaLibrary"?"qol-private-persona-library-v1:":kind==="personaCorrections"?"qol-private-persona-corrections-v1:":kind==="forYou"?"qol-private-for-you-chunks-v2:":"qol-private-scanner-v1:")+scope+":"+id+":"+i+":"+n);
  const scannerUuid=id=>typeof id==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id);
  const scannerCount=v=>Number.isSafeInteger(v)&&v>=0?v:0;
  const scannerText=(v,n)=>typeof v==="string"?v.slice(0,n):"";
  function scannerBot(r){return {id:r.id.toLowerCase(),name:scannerText(r.name,200),title:scannerText(r.title,200),creator:scannerText(r.creator,120),tags:Array.isArray(r.tags)?r.tags.filter(t=>typeof t==="string").slice(0,40).map(t=>t.slice(0,100)):[]};}
  function scannerIds(ids){if(!Array.isArray(ids)||ids.length>150000||ids.some(id=>!scannerUuid(id)))throw Error("Invalid scanner IDs");const out=ids.map(id=>id.toLowerCase());if(new Set(out).size!==out.length)throw Error("Duplicate scanner IDs");return out.sort();}
  function scannerPersonaUse(a,b){const out={};for(const source of [a,b])for(const [id,n] of Object.entries(source||{}))if(scannerUuid(id)&&Number.isSafeInteger(n)&&n>0&&(Object.hasOwn(out,id)||Object.keys(out).length<100)){const key=id.toLowerCase();out[key]=Math.max(out[key]||0,n);}return out;}
  const scannerDataKeys=scope=>["dsqForYouUsageV1:","dsqIdleFavoritesV1:","dsqScannerCollectionsV2:","dsqScannerMetadataV2:","dsqScannerInventoryV2:"].map(k=>k+scope);
  function scannerProjection(scope,d){
    const keys=scannerDataKeys(scope),[u,f,c,m,inv]=keys.map(k=>d[k]);
    const bots=Array.isArray(u?.bots)?u.bots:[],meta=Object.values(m?.rows||{}),collections=Array.isArray(c?.rows)?c.rows.filter(r=>r?.verified===true):[];
    if(bots.length>50000||meta.length>150000||collections.length>10000||[...bots,...meta].some(r=>!scannerUuid(r?.id)))throw Error("Invalid or oversized scanner projection");
    return {version:1,account:scope,exportedAt:now(),
      usage:u?{version:1,checkedAt:scannerCount(u.checkedAt),complete:u.complete===true,rows:scannerCount(u.rows),bots:bots.map(r=>({...scannerBot(r),userMessageCount:scannerCount(r.userMessageCount),conversationCount:scannerCount(r.conversationCount),confirmedUse:scannerCount(r.confirmedUse),personaUse:scannerPersonaUse(r.personaUse)})).sort((a,b)=>a.id.localeCompare(b.id))}:null,
      favorites:f?{version:1,checkedAt:scannerCount(f.checkedAt),ids:scannerIds(f.ids)}:null,
      collections:c?{version:2,checkedAt:scannerCount(c.checkedAt),complete:c.complete===true,rows:collections.map(r=>{if(!scannerUuid(r.id)||r.itemCount!==r.ids?.length)throw Error("Invalid scanner collection membership");return {id:r.id.toLowerCase(),name:scannerText(r.name,200),itemCount:r.itemCount,ids:scannerIds(r.ids),verified:true};}).sort((a,b)=>a.id.localeCompare(b.id))}:null,
      metadata:m?{version:2,checkedAt:scannerCount(m.checkedAt),rows:Object.fromEntries(meta.filter(r=>scannerCount(r.nativeVerifiedAt)).sort((a,b)=>a.id.localeCompare(b.id)).map(r=>[r.id.toLowerCase(),{...scannerBot(r),nativeVerifiedAt:scannerCount(r.nativeVerifiedAt)}]))}:null,
      inventory:inv?{checkedAt:scannerCount(inv.checkedAt),visited:Math.min(50000,scannerCount(inv.visited)),bots:Object.keys(inv.bots||{}).length,finished:inv.finished===true}:null};
  }
  function scannerValidate(scope,v){
    if(v?.version!==1||v.account!==scope||!scannerCount(v.exportedAt))throw Error("Scanner snapshot account mismatch");
    if(v.usage&&(!Array.isArray(v.usage.bots)||v.usage.version!==1)||v.metadata&&(!v.metadata.rows||v.metadata.version!==2)||v.collections&&(!Array.isArray(v.collections.rows)||v.collections.version!==2)||v.favorites&&v.favorites.version!==1)throw Error("Invalid scanner snapshot");
    const keys=scannerDataKeys(scope),clean=scannerProjection(scope,{[keys[0]]:v.usage,[keys[1]]:v.favorites,[keys[2]]:v.collections,[keys[3]]:v.metadata});
    clean.exportedAt=v.exportedAt;
    if(v.inventory)clean.inventory={checkedAt:scannerCount(v.inventory.checkedAt),visited:Math.min(50000,scannerCount(v.inventory.visited)),bots:Math.min(50000,scannerCount(v.inventory.bots)),finished:v.inventory.finished===true};
    return clean;
  }
  // Newest verified membership snapshots win; partial scans must never replace complete ones.
  // Usage counts are lower bounds: merge by maximum, never sum two devices' observations.
  function scannerMerge(local,remote){
    if(!remote)return local;if(!local)return remote;
    const newer=(a,b,flag)=>!a?b:!b?a:flag&&a[flag]!==b[flag]?(a[flag]?a:b):a.checkedAt>=b.checkedAt?a:b;
    const bestUsage=newer(local.usage,remote.usage,"complete"),bestMeta=newer(local.metadata,remote.metadata),bots=new Map((remote.usage?.bots||[]).map(r=>[r.id,r]));
    for(const r of local.usage?.bots||[]){const prev=bots.get(r.id);bots.set(r.id,prev?{...prev,...r,name:r.name||prev.name,title:r.title||prev.title,creator:r.creator||prev.creator,tags:r.tags.length?r.tags:prev.tags,userMessageCount:Math.max(r.userMessageCount,prev.userMessageCount),conversationCount:Math.max(r.conversationCount,prev.conversationCount),confirmedUse:Math.max(r.confirmedUse,prev.confirmedUse),personaUse:scannerPersonaUse(prev.personaUse,r.personaUse)}:r);}
    const rows={...(remote.metadata?.rows||{})};for(const [id,r] of Object.entries(local.metadata?.rows||{}))if(!rows[id]||r.nativeVerifiedAt>=rows[id].nativeVerifiedAt)rows[id]=r;
    return {version:1,account:local.account,exportedAt:Math.max(local.exportedAt,remote.exportedAt),
      usage:bestUsage?{...bestUsage,bots:[...bots.values()].sort((a,b)=>a.id.localeCompare(b.id))}:null,
      favorites:newer(local.favorites,remote.favorites),collections:newer(local.collections,remote.collections,"complete"),
      metadata:bestMeta?{...bestMeta,rows:Object.fromEntries(Object.entries(rows).sort(([a],[b])=>a.localeCompare(b)))}:null,
      inventory:newer(local.inventory,remote.inventory,"finished")};
  }
  const scannerCausalPayload=v=>{if(!v)return null;const {causal,...payload}=v;return payload;};
  async function scannerMembership(v){
    const m=new Map();
    for(const id of v?.favorites?.ids||[])m.set("f:"+id,{row:id,hash:"present"});
    for(const row of v?.collections?.rows||[])m.set("c:"+row.id,{row,hash:await privateFyDigest(row)});
    return m;
  }
  async function scannerCausalValidate(scope,v){
    const payload=scannerValidate(scope,scannerCausalPayload(v)),ops=v?.causal?.records;
    if(v?.causal?.version!==1||!ops||typeof ops!=="object"||Array.isArray(ops)||Object.keys(ops).length>170000)throw Error("Invalid scanner causal history.");
    const records=await scannerMembership(payload);
    for(const [id,op] of Object.entries(ops)){
      if(!/^[fc]:/.test(id)||!scannerUuid(id.slice(2))||!scannerUuid(op?.rev)||typeof op.deleted!=="boolean"||op.deleted===records.has(id)||op.hash!==(records.get(id)?.hash||""))throw Error("Invalid scanner causal membership operation.");
    }
    for(const id of records.keys())if(!Object.hasOwn(ops,id))throw Error("Missing causal membership operation.");
    return {...payload,causal:{version:1,records:ops}};
  }
  async function scannerCausalSeed(scope,payload){
    payload=scannerValidate(scope,payload);
    const revision=randomUuid(),records=Object.fromEntries([...await scannerMembership(payload)].map(([id,v])=>[id,{rev:revision,deleted:false,hash:v.hash}]));
    return scannerCausalValidate(scope,{...payload,causal:{version:1,records}});
  }
  async function scannerCausalReconcile(scope,local,remote,base){
    const rm=await scannerMembership(remote),lm=await scannerMembership(local),ops={...remote.causal.records},output=new Map(rm),nextBase=Object.create(null),rev=randomUuid();
    const keys=new Set([...Object.keys(ops),...lm.keys(),...Object.keys(base?.records||{})]);
    if(keys.size>170000)throw Error("Causal scanner membership history exceeds the safety limit; existing snapshots retained.");
    let conflicts=0,changed=0;
    const checks={f:local?.favorites?.checkedAt||0,c:local?.collections?.complete===true?local.collections.checkedAt||0:0};
    for(const id of keys){
      if(!/^[fc]:/.test(id)||!scannerUuid(id.slice(2)))throw Error("Invalid scanner acknowledgement identity.");
      const lane=id[0],a=lm.get(id),b=rm.get(id),localHash=a?.hash||"",cloudHash=b?.hash||"",prior=base?.records?.[id],op=ops[id];
      if(prior?.rev&&(!op||prior.rev===op.rev&&typeof prior.remoteHash==="string"&&prior.remoteHash!==op.hash))throw Error("Causal scanner history missing or inconsistent; existing records retained.");
      // Partial or absent sections cannot assert membership removals or alter a
      // completed collection. Keep the previous acknowledgement unchanged.
      if(!checks[lane]){if(prior)nextBase[id]=prior;continue;}
      if(prior&&checks[lane]<(base?.checks?.[lane]||0)){nextBase[id]=prior;continue;}
      if(localHash===cloudHash){nextBase[id]={hash:localHash,rev:op?.rev||null,remoteHash:cloudHash};continue;}
      const localChanged=prior?localHash!==prior.hash:!!a;
      const cloudChanged=prior?(op?.rev||null)!==prior.rev:!!op;
      const fresh=checks[lane]>(base?.checks?.[lane]||0);
      if(!localChanged){nextBase[id]={hash:localHash,rev:op?.rev||null,remoteHash:cloudHash};continue;}
      // With no baseline, unknown absences are not deletions and old cloud
      // tombstones cannot be resurrected. New non-conflicting records can join.
      if(!fresh||cloudChanged||!a&&!prior?.hash||!prior&&!!op){
        conflicts++;if(prior)nextBase[id]=prior;continue;
      }
      if(a)output.set(id,a);else output.delete(id);
      ops[id]={rev,deleted:!a,hash:localHash};nextBase[id]={hash:localHash,rev,remoteHash:localHash};changed++;
    }
    const merged=scannerMerge(local,scannerCausalPayload(remote));
    // Preserve snapshot coverage while composing only verified record changes.
    const favorites=[...output].filter(([k])=>k.startsWith("f:")).map(([,v])=>v.row).sort();
    const collections=[...output].filter(([k])=>k.startsWith("c:")).map(([,v])=>v.row).sort((a,b)=>a.id.localeCompare(b.id));
    if(remote.favorites||local.favorites)merged.favorites={version:1,checkedAt:Math.max(remote.favorites?.checkedAt||0,checks.f),ids:favorites};
    if(remote.collections||local.collections)merged.collections={version:2,checkedAt:Math.max(remote.collections?.checkedAt||0,checks.c),complete:remote.collections?.complete===true||local.collections?.complete===true,rows:collections};
    const value=await scannerCausalValidate(scope,{...merged,causal:{version:1,records:ops}});
    return {value,base:{version:1,checks:{f:Math.max(base?.checks?.f||0,checks.f),c:Math.max(base?.checks?.c||0,checks.c)},records:nextBase},conflicts,changed};
  }

  async function scannerDigest(v){if(!v)return "";const {exportedAt,...body}=v;return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(JSON.stringify(body)))),b=>b.toString(16).padStart(2,"0")).join("");}
  async function scannerTransform(bytes,compress,max){
    const stream=new Blob([bytes]).stream().pipeThrough(compress?new CompressionStream("gzip"):new DecompressionStream("gzip")),reader=stream.getReader(),parts=[];let size=0;
    try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>max){await reader.cancel();throw Error("Encrypted scanner snapshot exceeds current size limit; existing cloud snapshot retained");}parts.push(value);}}finally{reader.releaseLock();}
    const out=new Uint8Array(size);let offset=0;for(const p of parts){out.set(p,offset);offset+=p.length;}return out;
  }
  function manualPrivatePassphrase(passphrase){
    if(typeof passphrase!=="string"||passphrase.length<12||passphrase.length>1024)throw Error("Enter the shared passphrase (12–1024 characters).");
    return {password:passphrase};
  }
  const SHARD_COUNT=19;
  const shardVersion=kind=>kind==="forYouCausal"?4:["forYou","scannerCausal"].includes(kind)?3:2;
  const shardPaths=kind=>kind==="personaCorrectionsCausal"?[["corrections","rows","object"]]:kind==="scannerCausal"?[["usage","bots","array"],["favorites","ids","ids"],["collections","rows","array"],["metadata","rows","object"],["causal","records","object"]]:kind==="forYouCausal"?[["profiles","profiles","object"],["reviews","records","object"],["causal","records","object"]]:kind==="forYou"?[["profiles","profiles","object"],["reviews","records","object"]]:[["usage","bots","array"],["favorites","ids","ids"],["collections","rows","array"],["metadata","rows","object"]];
  const shardCanonical=v=>JSON.stringify(v,(_k,x)=>x&&typeof x==="object"&&!Array.isArray(x)?Object.fromEntries(Object.keys(x).sort().map(k=>[k,x[k]])):x);
  const shardBucket=(path,id)=>{let n=2166136261;for(const c of path+":"+id)n=Math.imul(n^c.charCodeAt(0),16777619);return 1+(n>>>0)%(SHARD_COUNT-1);};
  const shardAAD=(scope,kind,part)=>new TextEncoder().encode("qol-private-record-shards-v1:"+kind+":"+scope+":"+part);
  const shardHash=async v=>scannerB64(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(shardCanonical(v)))));
  const shardShape=m=>m&&m.count===SHARD_COUNT&&scannerUuid(m.id)&&/^[A-Za-z0-9+/=]{24}$/.test(m.salt||"")&&/^[A-Za-z0-9+/=]{16}$/.test(m.seal?.iv||"")&&typeof m.seal?.cipher==="string"&&m.seal.cipher.length<=4096&&/^[A-Za-z0-9+/=]+$/.test(m.seal.cipher);
  function shardSplit(value,kind){
    const header={...value},buckets=Array.from({length:SHARD_COUNT},()=>[]);
    for(const [section,field,type] of shardPaths(kind)){
      if(header[section]==null)continue;
      const source=header[section][field];
      header[section]={...header[section]};delete header[section][field];
      const entries=type==="object"?Object.entries(source):source.map(r=>type==="ids"?[r,r]:[r.id,r]);
      const seen=new Set();
      for(const [id,row] of entries){
        if(typeof id!=="string"||seen.has(id))throw Error("Duplicate private sync record identity.");
        seen.add(id);buckets[shardBucket(section,id)].push([section,id,row]);
      }
    }
    for(let i=1;i<SHARD_COUNT;i++)buckets[i].sort((a,b)=>a[0]<b[0]?-1:a[0]>b[0]?1:a[1]<b[1]?-1:a[1]>b[1]?1:0);
    buckets[0]=header;return buckets;
  }
  function shardJoin(buckets,kind){
    const root=buckets[0],paths=shardPaths(kind),records=new Map(paths.map(([s])=>[s,new Map()]));
    if(!root||typeof root!=="object"||Array.isArray(root))throw Error("Invalid private shard header.");
    for(let i=1;i<SHARD_COUNT;i++){
      if(!Array.isArray(buckets[i]))throw Error("Invalid private record shard.");
      for(const entry of buckets[i]){
        if(!Array.isArray(entry)||entry.length!==3)throw Error("Invalid private record.");
        const [s,id,row]=entry,map=records.get(s);
        if(!map||!root[s]||typeof id!=="string"||map.has(id)||shardBucket(s,id)!==i)throw Error("Duplicate or misplaced private record.");
        map.set(id,row);
      }
    }
    for(const [s,f,t] of paths)if(root[s]!=null){
      if(typeof root[s]!=="object"||Array.isArray(root[s])||Object.hasOwn(root[s],f))throw Error("Invalid private record section.");
      const entries=[...records.get(s)].sort(([a],[b])=>a<b?-1:a>b?1:0);
      if(t!=="object"&&entries.some(([id,r])=>t==="ids"?r!==id:r?.id!==id))throw Error("Private record identity mismatch.");
      root[s]={...root[s],[f]:t==="object"?Object.fromEntries(entries):entries.map(([,r])=>r)};
    }
    return root;
  }
  async function shardOpen(scope,remote,base,kind){
    const m=remote.manifest;
    if(!shardShape(m)||m.version!==shardVersion(kind)||remote.chunks?.length!==SHARD_COUNT)throw Error("Incomplete encrypted record snapshot.");
    const key=await scannerDerive(base,scannerUn64(m.salt));
    const open=async(c,part)=>await privateCrypto("decrypt",key,scannerUn64(c.iv),shardAAD(scope,kind,part),scannerUn64(c.cipher));
    const manifest=JSON.parse(new TextDecoder().decode(await open(m.seal,"manifest:"+m.id)));
    if(!Array.isArray(manifest)||manifest.length!==SHARD_COUNT)throw Error("Invalid encrypted record manifest.");
    const plains=[],buckets=[];let total=0;
    for(let i=0;i<SHARD_COUNT;i++){
      const c=remote.chunks[i];if(await shardHash(c)!==manifest[i])throw Error("Encrypted record shard does not match its manifest.");
      const bytes=await scannerTransform(await open(c,"shard:"+i),false,32*1024*1024-total);total+=bytes.length;
      const plain=new TextDecoder().decode(bytes);plains.push(plain);buckets.push(JSON.parse(plain));
    }
    const value=shardJoin(buckets,kind),decoded=kind==="scannerCausal"?await scannerCausalValidate(scope,value):kind==="personaCorrectionsCausal"?correctionCausalValidate(scope,value):kind==="forYouCausal"?await privateFyCausalValidate(scope,value):kind==="forYou"?privateFyValidate(scope,value):scannerValidate(scope,value);
    return {decoded,plains,key};
  }
  async function shardEncrypt(scope,value,base,kind,remote){
    const clock=()=>globalThis.performance?.now?.()??Date.now(),start=clock();
    const old=remote?.manifest?.version===shardVersion(kind)?await shardOpen(scope,remote,base,kind):null;
    const buckets=shardSplit(value,kind),plains=buckets.map(shardCanonical),encoder=new TextEncoder(),plainBytes=plains.map(v=>encoder.encode(v));
    if(plainBytes.reduce((n,b)=>n+b.length,0)>32*1024*1024)throw Error("Private record snapshot exceeds the supported size; existing snapshot retained.");
    const serializationMs=clock()-start;
    const salt=old?scannerUn64(remote.manifest.salt):crypto.getRandomValues(new Uint8Array(16)),key=old?old.key:await scannerDerive(base,salt),id=crypto.randomUUID(),chunks=[];
    const seal=async(bytes,part)=>{const iv=crypto.getRandomValues(new Uint8Array(12));return {iv:scannerB64(iv),cipher:scannerB64(await privateCrypto("encrypt",key,iv,shardAAD(scope,kind,part),bytes))};};
    let reusedShards=0,changedRecords=0,reusedRecords=0,deletedRecords=0;
    for(let i=0;i<SHARD_COUNT;i++){
      if(old&&old.plains[i]===plains[i]){chunks.push(remote.chunks[i]);reusedShards++;if(i)reusedRecords+=buckets[i].length;continue;}
      if(i){const prior=new Map((old?JSON.parse(old.plains[i]):[]).map(r=>[r[0]+":"+r[1],shardCanonical(r[2])]));for(const r of buckets[i]){const k=r[0]+":"+r[1];if(prior.get(k)===shardCanonical(r[2]))reusedRecords++;else changedRecords++;prior.delete(k);}deletedRecords+=prior.size;}
      const bytes=await scannerTransform(plainBytes[i],true,34000);
      chunks.push(await seal(bytes,"shard:"+i));
    }
    const hashes=await Promise.all(chunks.map(shardHash));
    const manifest={version:shardVersion(kind),id,count:SHARD_COUNT,salt:scannerB64(salt),seal:await seal(new TextEncoder().encode(JSON.stringify(hashes)),"manifest:"+id)};
    return {manifest,chunks,serializationMs:Math.round(serializationMs),encryptionMs:Math.round(clock()-start-serializationMs),reusedShards,changedRecords,reusedRecords,deletedRecords};
  }
  async function scannerDecrypt(scope,remote,base,kind="scanner"){
    const m=remote.manifest;if(!m)return null;
    if(kind==="scanner"&&m.version===3)return (await shardOpen(scope,remote,base,"scannerCausal")).decoded;
    if(kind==="personaCorrections"&&m.version===2)return (await shardOpen(scope,remote,base,"personaCorrectionsCausal")).decoded;
    if(kind==="forYou"&&m.version===4)return (await shardOpen(scope,remote,base,"forYouCausal")).decoded;
    if((kind==="scanner"||kind==="forYou")&&m.version===shardVersion(kind))return (await shardOpen(scope,remote,base,kind)).decoded;
    const k=await scannerDerive(base,scannerUn64(m.salt)),parts=[];
    if(!Array.isArray(remote.chunks)||remote.chunks.length!==m.count)throw Error("Incomplete encrypted scanner data");
    try{for(let i=0;i<m.count;i++){const c=remote.chunks[i];parts.push(await privateCrypto("decrypt",k,scannerUn64(c.iv),scannerAAD(scope,m.id,i,m.count,kind),scannerUn64(c.cipher)));}}catch{throw Error("The private scanner key does not match the cloud snapshot. Re-enter the same passphrase on this device.");}
    const packed=new Uint8Array(parts.reduce((n,p)=>n+p.length,0));let offset=0;for(const p of parts){packed.set(p,offset);offset+=p.length;}
    const value=JSON.parse(new TextDecoder().decode(await scannerTransform(packed,false,32*1024*1024)));return kind==="personaLibrary"?libraryProjection(scope,value):kind==="personaCorrections"?correctionValidate(scope,value):kind==="forYou"?privateFyValidate(scope,value):scannerValidate(scope,value);
  }
  async function scannerEncrypt(scope,v,base,kind="scanner"){
    const packed=await scannerTransform(new TextEncoder().encode(JSON.stringify(v)),true,19*34000);
    const salt=crypto.getRandomValues(new Uint8Array(16)),id=crypto.randomUUID(),k=await scannerDerive(base,salt),n=Math.ceil(packed.length/34000),chunks=[];
    for(let i=0;i<n;i++){const iv=crypto.getRandomValues(new Uint8Array(12));const cipher=scannerB64(await privateCrypto("encrypt",k,iv,scannerAAD(scope,id,i,n,kind),packed.slice(i*34000,(i+1)*34000)));chunks.push({iv:scannerB64(iv),cipher});}
    return {manifest:{version:1,id,count:n,salt:scannerB64(salt)},chunks};
  }
  async function scannerStatus(){
    const {state,auth}=await getSyncContext(),d=await strictStorageGet([SCANNER_SYNC_CONFIG,SCANNER_SYNC_STATUS,SCANNER_RECEIPT,SCANNER_SCAN_CONFIG]);
    const c=d[SCANNER_SYNC_CONFIG]||{role:"local",interval:15};let unlocked=false;
    if(scannerConfigMatches(c,state)&&auth.token)try{unlocked=!!await scannerVault("get",scannerVaultId(c));}catch{}
    let receipt=null;try{receipt=await verifiedScannerAccount(false);}catch{}
    // One asynchronous native verification per Options session. A saved
    // device key is not reported as unlocked for an unverified account.
    if(IS_ANDROID_OPTIONS&&!receipt&&!optionsAccountProbe&&Date.now()>=optionsProbeRetryAt){
      optionsProbeRetryAt=Date.now()+15000;
      void verifiedScannerAccount(true).then(async account=>{
        await storageSet({[SCANNER_RECEIPT]:account});
      }).catch(()=>{});
    }
    unlocked=unlocked&&receipt?.key===c.scope;
    return {ok:true,role:c.role,causalScanner:c.causalScanner===true,personaCorrections:c.personaCorrections===true,interval:c.interval||15,scope:c.scope||null,label:c.label||"",unlocked,linked:!!(state.accountId&&auth.token),paused:state.paused,receipt:scannerScope(receipt?.key)?{key:receipt.key,label:receipt.label,checkedAt:receipt.checkedAt}:null,scanMode:d[SCANNER_SCAN_CONFIG]?.mode==="background"?"foreground slices":d[SCANNER_SCAN_CONFIG]?.mode||"disabled",status:d[SCANNER_SYNC_STATUS]?.scope===c.scope&&d[SCANNER_SYNC_STATUS]?.cloudAccount===state.accountId&&d[SCANNER_SYNC_STATUS]?.deviceId===state.deviceId?d[SCANNER_SYNC_STATUS]:null};
  }
  async function scannerSetStatus(c,patch){
    const previous=(await strictStorageGet([SCANNER_SYNC_STATUS]))[SCANNER_SYNC_STATUS];
    const old=previous?.scope===c.scope&&previous?.cloudAccount===c.cloudAccount&&previous?.deviceId===c.deviceId?previous:{};
    const value={...old,...patch,scope:c.scope,cloudAccount:c.cloudAccount,deviceId:c.deviceId,at:now()};
    if(!await storageSet({[SCANNER_SYNC_STATUS]:value})||!equalValue((await strictStorageGet([SCANNER_SYNC_STATUS]))[SCANNER_SYNC_STATUS],value))throw Error("Scanner status write not confirmed.");
  }
  async function ensureScannerAlarm(){/* The foreground sync scheduler owns timing. */}
  async function scannerConfigure(message){
    const role=String(message.role||"");if(!SCANNER_ROLES.includes(role))throw Error("Choose a scanner device preset.");
    const {state,auth}=await getSyncContext(),d=await strictStorageGet([SCANNER_SYNC_CONFIG,SCANNER_RECEIPT,SCANNER_SCAN_CONFIG,SCANNER_JOB]);
    const old=d[SCANNER_SYNC_CONFIG],receipt=d[SCANNER_RECEIPT],scan=d[SCANNER_SCAN_CONFIG]||{};
    let scope=message.scope||old?.scope||receipt?.key||scan.key;
    if(role==="local"){const native=await verifiedScannerAccount(true);scope=native.key;}
    const c={version:1,role,causalScanner:message.causalScanner===true||(message.causalScanner===undefined&&old?.scope===scope&&old?.causalScanner===true),personaCorrections:message.personaCorrections===true||(message.personaCorrections===undefined&&old?.scope===scope&&old?.personaCorrections===true),scope:scannerScope(scope)?scope:null,label:receipt?.key===scope?String(receipt.label||"").slice(0,80):old?.scope===scope?old.label:"",cloudAccount:state.accountId,deviceId:state.deviceId,interval:[5,15,30,60,180,720].includes(Number(message.interval))?Number(message.interval):15};
    if(scannerSharing(c)){
      const native=await verifiedScannerAccount(true);if(native.key!==scope)throw Error("Native account changed.");
      c.label=native.label;
      if(!await storageSet({[SCANNER_RECEIPT]:native}))throw Error("Could not retain verified account.");
      if(!state.accountId||!auth.token||!await cloudProviderSelected())throw Error("Link this device to QoL Cloud Sync first.");
      if(!scannerScope(scope)||native.key!==scope)throw Error("Verify your SpicyChat account in QoL For You or Your Stats first.");
      let base=scannerConfigMatches(old,state)&&old.scope===scope?await scannerVault("get",scannerVaultId(old)):null;
      const password=typeof message.passphrase==="string"?message.passphrase:"";
      if(password){
        if(password.length<12||password.length>1024)throw Error("Use the same passphrase of at least 12 characters on each device.");
        base={password};
        if(!state.paused){const remote=await privateScannerTransport({action:"read",scope},null,true);await scannerDecrypt(scope,remote,base);}
      }
      if(!base)throw Error("Enter your private scanner passphrase once on this device.");
      if(password)await scannerVault("put",scannerVaultId(c),base);
      // Confirm that an extension restart can retrieve a non-extractable derivation key.
      const saved=await scannerVault("get",scannerVaultId(c));if(!saved||saved.extractable)throw Error("This browser could not persist a private encryption key.");
    }
    const scanEnabled=role==="producer"||role==="both"||role==="local";
    let nextScan={...scan};
    if(!scanEnabled){c.previousScanMode=old?.previousScanMode||scan.mode||"background";nextScan={...scan,mode:"disabled",enabled:false};}
    else {
      let m=scan.mode;if(!m||m==="disabled")m=old?.previousScanMode||"background";
      if(!["background","idle","custom","manual"].includes(m))m="background";
      // Native Android schedules bounded slices only in the foreground.
      if(m!=="manual")m="background";
      nextScan={inventory:true,favorites:true,collections:true,local:true,metadata:true,history:false,...(scan.key===c.scope?scan:{}),key:c.scope||scan.key||null,mode:m,enabled:m!=="manual"};
    }
    const writes={[SCANNER_SYNC_CONFIG]:c,[SCANNER_SCAN_CONFIG]:nextScan};
    const j=d[SCANNER_JOB];
    if(j&&(!scanEnabled||nextScan.key!==j.key)&&["running","queued","waiting"].includes(j.phase)){writes[SCANNER_JOB]={...j,phase:"paused",rolePaused:true};}
    else if(j?.rolePaused&&scanEnabled&&nextScan.key===j.key){writes[SCANNER_JOB]={...j,phase:"queued",rolePaused:false,retryAt:0,nextSliceAt:0};}
    const latest=(await getSyncContext()).state;
    if(latest.accountId!==state.accountId||latest.deviceId!==state.deviceId)throw Error("Linked QoL account changed. Retry this scanner setup.");
    if(!await storageSet(writes))throw Error("Could not save this device's scanner preset.");
    const retained=await strictStorageGet([SCANNER_SYNC_CONFIG,SCANNER_SCAN_CONFIG,...(writes[SCANNER_JOB]?[SCANNER_JOB]:[])]);
    if(retained[SCANNER_SYNC_CONFIG]?.role!==role||retained[SCANNER_SYNC_CONFIG]?.scope!==c.scope||
      (!scanEnabled&&(retained[SCANNER_SCAN_CONFIG]?.mode!=="disabled"||retained[SCANNER_SCAN_CONFIG]?.enabled!==false))||
      (writes[SCANNER_JOB]&&retained[SCANNER_JOB]?.phase!==writes[SCANNER_JOB].phase))throw Error("Scanner preset storage acknowledgement unconfirmed.");

    if(old&&scannerSharing(old)&&(!scannerSharing(c)||scannerVaultId(old)!==scannerVaultId(c)))try{await scannerVault("delete",scannerVaultId(old));}catch{}
    if(!scannerSharing(c))await storageRemove([SCANNER_SYNC_CACHE,"dsqPersonaCorrectionsCloudCacheV1","dsqPersonaLibraryCloudCacheV1"]);
    await scannerSetStatus(c,{message:scannerSharing(c)?"Automatic private scanner sync enabled.":role==="off"?"Scanning and scanner sharing disabled.":"Local scanning only; automatic sharing disabled.",lastDigest:null,lastRemoteId:null});
    await ensureScannerAlarm({soon:true});
    if(role==="receiver"&&!state.paused){try{await autoScannerRun({explicit:true});}catch(e){await scannerSetStatus(c,{message:safeErrorMessage(e)});}}
    return scannerStatus();
  }
  const correctionKey=scope=>"dsqPersonaHistoryCorrectionsV1:"+scope;
  const correctionImportedKey=scope=>"dsqPersonaHistoryCorrectionsImportedV1:"+scope;
  function correctionValidate(scope,v){
    if(v?.version!==1||v.account!==scope||!v.rows||typeof v.rows!=="object"||Array.isArray(v.rows)||Object.keys(v.rows).length>50000)throw Error("Invalid private Persona corrections.");
    const rows={};
    for(const [id,r] of Object.entries(v.rows).sort(([a],[b])=>a.localeCompare(b))){
      if(!scannerUuid(id)||id!==id.toLowerCase()||!scannerUuid(r?.botId)||r.botId!==r.botId.toLowerCase()||!Number.isSafeInteger(r.at)||r.at<=0||!(r.reset===true||r.personaId===null||scannerUuid(r.personaId)))throw Error("Invalid Persona correction identity.");
      rows[id]={botId:r.botId,at:r.at,...(r.reset===true?{reset:true}:{personaId:r.personaId===null?null:r.personaId.toLowerCase()})};
    }
    return {version:1,account:scope,rows};
  }
  function correctionMerge(scope,a,b){
    const rows={...a?.rows};
    for(const [id,r] of Object.entries(b?.rows||{})){
      const old=rows[id];if(old&&old.botId!==r.botId)throw Error("Conflicting conversation identity in Persona corrections; existing data retained.");
      // Latest explicit edit wins. Reset wins an exact tie; UUID order resolves other ties.
      const order=v=>v.reset===true?"~":v.personaId||"";
      if(!old||r.at>old.at||r.at===old.at&&order(r)>order(old))rows[id]=r;
    }
    return correctionValidate(scope,{version:1,account:scope,rows});
  }
  // Encrypted, append-only Persona exchange. Neither assignments nor identity
  // mappings become active on the receiving device without local review.
  function libraryFolderOrder(value){
    if(value==null)return null;
    if(value.version!==1||!Number.isSafeInteger(value.at)||value.at<=0||value.at>now()+86400000||!Array.isArray(value.folders)||value.folders.length>200||value.folders.some(f=>typeof f!=='string'||!f.trim()||f.length>120)||new Set(value.folders).size!==value.folders.length)throw Error('Invalid private folder order.');
    return {version:1,at:value.at,folders:value.folders.slice()};
  }
  function libraryProjection(scope,source){
    if(!source)return null;
    if(source.format!=='dsq-persona-library'||source.version!==1||source.scope!==scope||!Array.isArray(source.rows))throw Error('Invalid private Persona library.');
    const rows=source.rows.map(r=>{
      if(!scannerUuid(r.local)||!Array.isArray(r.ids)||!r.ids.every(scannerUuid)||!Array.isArray(r.versions)||!r.versions.some(v=>v.id===r.head))throw Error('Invalid Persona identity.');
      const versions=r.versions.map(v=>{
        if(!scannerUuid(v.id)||!Number.isSafeInteger(v.at)||typeof v.data?.name!=='string'||typeof v.data?.highlights!=='string'||!/^[a-f0-9]{64}$/.test(v.hash)||v.data.image&&!/^[a-f0-9]{64}$/.test(v.data.image))throw Error('Invalid Persona revision.');
        return {id:v.id,hash:v.hash,at:v.at,data:v.data,keep:!!v.keep};
      });
      return {local:r.local,ids:r.ids,archived:!!r.archived,head:r.head,versions};
    });
    const images={},refs=new Set(rows.flatMap(r=>r.versions.map(v=>v.data.image)).filter(Boolean));
    for(const [id,src] of Object.entries(source.images||{})){
      if(!refs.has(id)||typeof src!=='string'||src.length>7100000||!/^data:image\/(jpeg|png|webp);base64,[a-z0-9+/]+=*$/i.test(src))throw Error('Invalid private avatar reference.');
      images[id]=src;
    }
    const folderOrder=libraryFolderOrder(source.folderOrder);
    return {format:'dsq-persona-library',version:1,scope,rows,...(folderOrder?{folderOrder}:{}),...(Object.keys(images).length?{images}:{})};
  }
  function combineLibrary(scope,remote,local){
    const map=new Map();
    for(const r of [...(remote?.rows||[]),...(local?.rows||[])]){
      const existing=map.get(r.local);
      if(!existing){map.set(r.local,structuredClone(r));continue;}
      existing.ids=[...new Set([...existing.ids,...r.ids])].sort();
      const versions=new Map(existing.versions.map(v=>[v.id,v]));
      for(const v of r.versions){
        const prior=versions.get(v.id);
        if(prior&&prior.hash!==v.hash)throw Error('Private Persona conflict. Both copies retained.');
        if(!prior){versions.set(v.id,v);if(v.id===r.head)existing.head=v.id;}
        else if(v.keep)prior.keep=true;
      }
      existing.versions=[...versions.values()].sort((a,b)=>b.at-a.at||a.id.localeCompare(b.id));
    }
    const rows=[...map.values()].sort((a,b)=>a.local.localeCompare(b.local));
    for(const r of rows)r.ids.sort();
    const images={...remote?.images,...local?.images};
    const orders=[remote?.folderOrder,local?.folderOrder].filter(Boolean).map(libraryFolderOrder).sort((a,b)=>b.at-a.at||JSON.stringify(a.folders).localeCompare(JSON.stringify(b.folders)));
    return {format:'dsq-persona-library',version:1,scope,rows,...(orders.length?{folderOrder:orders[0]}:{}),...(Object.keys(images).length?{images}:{})};
  }
  async function syncLibrary(c,base,verify){
    const scope=c.scope,kind='personaLibrary',key='dsqPersonaLibraryV1:'+scope,inbox='dsqPersonaInboxV1:'+scope;
    const consent=async()=>{const k='dsqPersonaConsentV1:'+scope,d=(await strictStorageGet([k]))[k];return d?.deviceId===c.deviceId&&d?.cloudAccount===c.cloudAccount&&!!c.deviceId&&!!c.cloudAccount;};
    if(!await consent())return '';
    await verify();
    const imageConsent=async()=>{const k='dsqPersonaConsentV1:'+scope;return (await strictStorageGet([k]))[k]?.avatars===true;};
    const avatars=await imageConsent();
    const check=async()=>{await verify();if(!await consent()||avatars!==await imageConsent())throw Error('Persona sharing changed.');};
    const local=scannerUpload(c)?libraryProjection(scope,(await strictStorageGet([key]))[key]):null;
    const result=await privateScannerTransport({action:'read',scope,kind},null,true);
    let remote=await scannerDecrypt(scope,result,base,kind),note='';
    if(local?.rows.length||local?.folderOrder){
      const merged=combineLibrary(scope,remote,local);
      // Preserve remote images even on text-only producers. New uploads need
      // additional consent. Try the most recent heads first, then revisions.
      const original=merged.images,images={...original};
      let deferred=0,added=0;
      if(avatars){
        const versions=local.rows.flatMap(r=>r.versions.map(v=>({v,head:v.id===r.head}))).sort((a,b)=>Number(b.head)-Number(a.head)||b.v.at-a.v.at);
        let remaining=760000-Object.values(images).reduce((n,x)=>n+x.length,0);
        const seen=new Set();
        for(const {v} of versions){
          const id=v.data.image;
          if(!id||images[id]||seen.has(id))continue;
          seen.add(id);
          if(remaining<64){deferred++;continue;}
          const k='dsqPersonaImageV1:'+scope+':'+id,src=(await strictStorageGet([k]))[k];
          if(typeof src!=='string'||src.length>remaining||!/^data:image\/(jpeg|png|webp);base64,[a-z0-9+/]+=*$/i.test(src)){deferred++;continue;}
          const digest=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',scannerUn64(src.split(',')[1]))),b=>b.toString(16).padStart(2,'0')).join('');
          if(digest!==id){deferred++;continue;}
          images[id]=src;remaining-=src.length;added++;
        }
        if(added)merged.images=images;
      }
      if(!equalValue(merged,remote)){
        let encrypted;
        try{encrypted=await scannerEncrypt(scope,merged,base,kind);}
        catch(e){
          if(!added||!/size limit/.test(e.message))throw e;
          if(original)merged.images=original;else delete merged.images;
          deferred+=added;added=0;
          if(!equalValue(merged,remote))encrypted=await scannerEncrypt(scope,merged,base,kind);
        }
        await check();
        if(encrypted){
        await privateScannerTransport({action:'write',scope,kind,expected:result.manifest,addingAvatars:added>0,...encrypted},null,true);remote=merged;
        }
      }
      if(deferred)note=' '+deferred+' avatars unavailable or over the sync limit. Use a portable backup.';
    }
    if(scannerDownload(c)&&remote){
      const prior=libraryProjection(scope,(await strictStorageGet([inbox]))[inbox]);
      const next=combineLibrary(scope,prior,remote);
      if(!avatars){if(prior?.images)next.images=prior.images;else delete next.images;}
      await check();
      if(!equalValue(next,prior)&&(!await storageSet({[inbox]:next})||!equalValue((await strictStorageGet([inbox]))[inbox],next)))throw Error('Persona inbox save unconfirmed.');
    }
    return 'Private Persona sync checked.'+note;
  }
  const correctionIdentity=r=>scannerUuid(r?.rev)&&Array.isArray(r.parents)&&r.parents.length<=256&&r.parents.every(scannerUuid)&&new Set(r.parents).size===r.parents.length&&!r.parents.includes(r.rev);
  function correctionCausalValidate(scope,v){
    if(v?.version!==1||v.account!==scope||!v.corrections?.rows)throw Error("Invalid causal Persona correction snapshot.");
    const plain=correctionValidate(scope,{version:1,account:scope,rows:v.corrections.rows}),rows={};
    for(const [id,row] of Object.entries(plain.rows)){
      const raw=v.corrections.rows[id];if(!correctionIdentity(raw))throw Error("Invalid causal Persona revision.");
      rows[id]={...row,rev:raw.rev,parents:[...raw.parents].sort()};
    }
    return {version:1,account:scope,corrections:{rows}};
  }
  function correctionCausalMerge(scope,local,remote){
    const rows={...(remote?.corrections?.rows||{})},legacy=correctionValidate(scope,{version:1,account:scope,rows:local?.rows||{}});let conflicts=0;
    for(const [id,row] of Object.entries(legacy.rows)){
      const source=local.rows[id],old=rows[id];
      const candidate={...row,rev:correctionIdentity(source)?source.rev:randomUuid(),parents:correctionIdentity(source)?[...source.parents].sort():[]};
      if(!old){rows[id]=candidate;continue;}
      if(old.botId!==row.botId){conflicts++;continue;}
      const same=old.at===row.at&&old.reset===row.reset&&old.personaId===row.personaId;
      if(old.rev===candidate.rev){if(!same||!equalValue(old.parents,candidate.parents))throw Error("Conflicting Persona correction revision; existing copies retained.");continue;}
      if(candidate.parents.includes(old.rev)&&old.parents.every(p=>candidate.parents.includes(p))){rows[id]=candidate;continue;}
      if(old.parents.includes(candidate.rev)&&candidate.parents.every(p=>old.parents.includes(p)))continue;
      if(same){
        if(!correctionIdentity(source))continue;
        const parents=[...new Set([old.rev,candidate.rev,...old.parents,...candidate.parents])].sort();
        if(parents.length<=256){rows[id]={...row,rev:randomUuid(),parents};continue;}
      }
      conflicts++;
    }
    return {value:correctionCausalValidate(scope,{version:1,account:scope,corrections:{rows}}),conflicts};
  }
  function correctionCausalSeed(scope,legacy){
    return correctionCausalMerge(scope,legacy,null).value;
  }
  async function syncPersonaCorrections(c,base,verify){
    if(c.personaCorrections!==true)return "";
    const scope=c.scope,key=correctionKey(scope),imported=correctionImportedKey(scope);
    const d=await strictStorageGet([key,imported]),local=d[key]===undefined?null:correctionValidate(scope,{...d[key],account:scope});
    const r=await privateScannerTransport({action:"read",scope,kind:"personaCorrections"},null,true);
    let remote=await scannerDecrypt(scope,r,base,"personaCorrections"),uploaded=false,downloaded=false,conflicts=0;
    const formatKey="dsqPersonaCorrectionFormatV1:"+scope,format=(await strictStorageGet([formatKey]))[formatKey];
    if(format?.cloudAccount===c.cloudAccount&&format?.deviceId===c.deviceId&&format.version===2&&r.manifest?.version!==2)throw Error("Causal Persona history is missing or downgraded; existing copies retained.");
    const causal=r.manifest?.version===2||c.causalScanner===true;
    if(scannerUpload(c)&&(local||remote&&causal&&r.manifest?.version!==2)){
      let merged;
      if(causal){
        const seed=r.manifest?.version===2?remote:remote?correctionCausalSeed(scope,remote):null;
        const result=correctionCausalMerge(scope,d[key]||{rows:{}},seed);merged=result.value;conflicts=result.conflicts;
      }else merged=correctionMerge(scope,local,remote);
      if(!equalValue(merged,remote)){
        const encrypted=causal?await shardEncrypt(scope,merged,base,"personaCorrectionsCausal",r):await scannerEncrypt(scope,merged,base,"personaCorrections");
        await verify();await privateScannerTransport({action:"write",scope,kind:"personaCorrections",expected:r.manifest,...encrypted},null,true);
        if(causal){const confirmed=await privateScannerTransport({action:"read",scope,kind:"personaCorrections"},null,true);if(!equalValue(confirmed.manifest,encrypted.manifest))throw Error("Persona correction upload not confirmed.");await scannerDecrypt(scope,confirmed,base,"personaCorrections");}
        remote=merged;uploaded=true;
      }
    }
    if(scannerDownload(c)&&remote){
      const prior=d[imported]===undefined?null:correctionValidate(scope,d[imported]);
      const merged=causal&&remote.corrections?{version:1,account:scope,rows:remote.corrections.rows}:correctionMerge(scope,prior,remote);
      await verify();if(!equalValue(merged,d[imported])){if(!await storageSet({[imported]:merged})||!equalValue((await strictStorageGet([imported]))[imported],merged))throw Error("Could not verify received Persona corrections.");downloaded=true;}
    }
    if(causal&&remote?.corrections){await verify();const pin={cloudAccount:c.cloudAccount,deviceId:c.deviceId,version:2};if(!equalValue(pin,format)&&(!await storageSet({[formatKey]:pin})||!equalValue((await strictStorageGet([formatKey]))[formatKey],pin)))throw Error("Persona causal format acknowledgement not saved.");}
    return (uploaded||downloaded?"Persona corrections synced.":"Persona corrections up to date.")+(conflicts?" "+conflicts+" concurrent corrections retained; make a new explicit correction to resolve.":"");
  }
  async function autoScannerRun({explicit=false}={}){
    const {state,auth}=await getSyncContext(),d=await strictStorageGet([SCANNER_SYNC_CONFIG,SCANNER_SYNC_STATUS,SCANNER_JOB]),c=d[SCANNER_SYNC_CONFIG];
    if(!scannerConfigMatches(c,state)||!auth.token||state.paused||!state.automatic||!await cloudProviderSelected())return {ok:true,skipped:true,message:"Private scanner sync is disabled, paused or not enrolled."};
    const status=d[SCANNER_SYNC_STATUS]?.scope===c.scope&&d[SCANNER_SYNC_STATUS]?.deviceId===c.deviceId&&d[SCANNER_SYNC_STATUS]?.cloudAccount===c.cloudAccount?d[SCANNER_SYNC_STATUS]:{};
    if(!explicit&&now()-(status.lastCheckAt||0)<(c.interval||15)*60000)return {ok:true,skipped:true};
    try{
      if(Number((await getBackoff()).until||0)>now())return {ok:true,skipped:true,message:"Cloud service temporarily in backoff."};
      await requireScannerScope(c.scope,true);const base=await scannerVault("get",scannerVaultId(c));if(!base)throw Error("Unlock scanner sync with your passphrase on this device.");
      const verify=async()=>{await requireScannerScope(c.scope,false);const latest=await getSyncContext(),v=(await strictStorageGet([SCANNER_SYNC_CONFIG]))[SCANNER_SYNC_CONFIG];if(!scannerConfigMatches(v,latest.state)||v.scope!==c.scope||v.role!==c.role||v.personaCorrections!==c.personaCorrections||v.causalScanner!==c.causalScanner||latest.state.paused||latest.auth.token!==auth.token||!await cloudProviderSelected())throw Error("Scanner sync account or device role changed.");};
      let correctionStatus="",correctionError=false;try{correctionStatus=await syncPersonaCorrections(c,base,verify);}catch(e){correctionError=true;correctionStatus="Persona corrections: "+safeErrorMessage(e);}
      if( ["0.3.34","0.3.35","0.3.36","0.3.37","0.3.38"].includes(String(window.__spicyChatQolBundledVersion)))try{const result=await syncLibrary(c,base,verify);if(result)correctionStatus=[correctionStatus,result].filter(Boolean).join(' · ');}catch(e){correctionError=true;correctionStatus+=' Persona Library: '+safeErrorMessage(e);}
      const j=d[SCANNER_JOB],active=j?.key===c.scope&&["queued","running","waiting"].includes(j.phase);
      // Share committed lightweight evidence progressively, independent of deep recovery.
      const local=scannerUpload(c)?scannerProjection(c.scope,await strictStorageGet(scannerDataKeys(c.scope))):null;
      const actualLocal=local&&[local.usage,local.favorites,local.collections,local.metadata,local.inventory].some(Boolean)?local:null;
      const digest=await scannerDigest(actualLocal);
      const upload=!!actualLocal&&(explicit||digest!==status.lastDigest||c.causalScanner===true&&status.causalFormat!==3);
      if(!upload&&!scannerDownload(c)){const message=correctionStatus||(active?"Scanner working; upload will run when results settle.":"No new scanner results.");await scannerSetStatus(c,{message,lastCheckAt:now()});return {ok:!correctionError,skipped:true,message};}
      const remote=await privateScannerTransport({action:"read",scope:c.scope},null,true);
      let decoded=null;
      if(remote.manifest&&(upload||explicit||remote.manifest.id!==status.lastRemoteId))decoded=await scannerDecrypt(c.scope,remote,base);

      let uploaded=false,downloaded=false,remoteId=remote.manifest?.id||null,causalAck=null,causalConflicts=0;
      if(status.causalFormat===3&&remote.manifest?.version!==3)throw Error("Causal scanner history is missing or downgraded; existing records retained.");
      const causal=remote.manifest?.version===3||c.causalScanner===true,ackKey="dsqScannerCausalAckV1:"+c.scope;
      if(upload){
        let merged;
        if(causal){
          const seed=remote.manifest?.version===3?decoded:decoded?await scannerCausalSeed(c.scope,decoded):await scannerCausalSeed(c.scope,{...actualLocal,favorites:null,collections:null});
          const prev=(await strictStorageGet([ackKey]))[ackKey];
          const bound=prev?.cloudAccount===c.cloudAccount&&prev?.deviceId===c.deviceId&&prev?.value?.version===1&&prev.value.records&&typeof prev.value.records==="object"&&!Array.isArray(prev.value.records)&&Object.values(prev.value.records).every(r=>r&&typeof r.hash==="string"&&(r.rev===null||scannerUuid(r.rev)));
          const resolved=await scannerCausalReconcile(c.scope,actualLocal,seed,bound?prev.value:null);
          merged=resolved.value;causalConflicts=resolved.conflicts;causalAck={cloudAccount:c.cloudAccount,deviceId:c.deviceId,value:resolved.base};
        }else merged=scannerMerge(actualLocal,decoded);
        if(causal&&remote.manifest?.version!==3||await scannerDigest(merged)!==await scannerDigest(decoded)){
          const encrypted=causal?await shardEncrypt(c.scope,{...merged,exportedAt:now()},base,"scannerCausal",remote):remote.manifest?.version===2?await shardEncrypt(c.scope,{...merged,exportedAt:now()},base,"scanner",remote):await scannerEncrypt(c.scope,{...merged,exportedAt:now()},base);await verify();
          await privateScannerTransport({action:"write",scope:c.scope,expected:remote.manifest,...encrypted},null,true);remoteId=encrypted.manifest.id;uploaded=true;decoded=merged;
          if(causal){const confirmed=await privateScannerTransport({action:"read",scope:c.scope},null,true);if(!equalValue(confirmed.manifest,encrypted.manifest))throw Error("Causal scanner upload not confirmed.");await scannerDecrypt(c.scope,confirmed,base);}
        }
      }
      if(scannerDownload(c)&&decoded){
        const key="dsqScannerImportedV1:"+c.scope,previous=(await strictStorageGet([key]))[key];
        // Keep locally downloaded evidence separate; never overwrite a native scan or Job.
        const payload=scannerCausalPayload(decoded),merged=scannerMerge(previous?.account===c.scope?scannerValidate(c.scope,previous):null,payload);
        if(decoded.causal){if(payload.favorites)merged.favorites=payload.favorites;if(payload.collections?.complete)merged.collections=payload.collections;}
        await verify();if(await scannerDigest(merged)!==await scannerDigest(previous)){if(!await storageSet({[key]:merged})||!equalValue((await strictStorageGet([key]))[key],merged))throw Error("Could not confirm received scanner results.");downloaded=true;}
      }
      if(causalAck){await verify();if(!await storageSet({[ackKey]:causalAck})||!equalValue((await strictStorageGet([ackKey]))[ackKey],causalAck))throw Error("Causal scanner acknowledgement not confirmed.");}
      const patch={causalConflicts,...(remote.manifest?.version===3||causal&&uploaded?{causalFormat:3}:{}),message:uploaded&&downloaded?"Scanner data uploaded and received.":uploaded?"Scanner results uploaded automatically.":downloaded?"Scanner results received automatically.":remote.manifest?"Scanner sync up to date.":"Waiting for a scanning device to upload results.",lastCheckAt:now(),lastRemoteId:remoteId};
      if(correctionStatus)patch.message+=" · "+correctionStatus;if(upload)patch.lastDigest=digest;if(uploaded)patch.lastUploadAt=now();if(downloaded)patch.lastDownloadAt=now();
      await scannerSetStatus(c,patch);return {ok:!correctionError,uploaded,downloaded,message:patch.message};
    }catch(e){await scannerSetStatus(c,{message:safeErrorMessage(e),lastCheckAt:now()});return {ok:false,message:safeErrorMessage(e)};}
  }
  function scannerOptionsSender(sender){return sender?.id===chrome.runtime.id&&typeof sender.url==="string"&&sender.url.split(/[?#]/)[0]===chrome.runtime.getURL("options.html");}

  // Separate, explicitly invoked encrypted snapshot transport. Never project into settings.
  async function privateForYouTransport(message, sender, causalInternal=false) {
    if(IS_ANDROID_OPTIONS)throw Error('Private For You requires the main WebView.');
    await requireScannerScope(String(message.scope||''),true);
    const scope = String(message.scope || '');
    if (!scannerScope(scope)) throw Error('Invalid private account scope.');
    const {state, auth} = await getSyncContext();
    const consentKey=privateFyConsentKey(scope);
    if (!state.accountId || !auth.token || state.paused || !await cloudProviderSelected() || (await strictStorageGet([consentKey]))[consentKey]!==true) throw Error('Link/unpause Cloud Sync and enable private For You sync first.');
    const manual=["read-decoded","write-shards","convert-format"].includes(message.action);
    let legacyRecovery=false;
    const verifyManual=async()=>{
      await requireScannerScope(scope,false);
      const latest=await getSyncContext(),d=await strictStorageGet([SCANNER_RECEIPT,consentKey]);
      if(latest.state.accountId!==state.accountId||latest.state.deviceId!==state.deviceId||latest.auth.token!==auth.token||latest.state.paused||!await cloudProviderSelected()||d[SCANNER_RECEIPT]?.key!==scope||d[consentKey]!==true)throw Error("Account or private For You consent changed.");
    };
    const key = 'qolPrivateForYouV1_' + scope,chunkKey=i=>key+'_'+i,cacheKey='dsqPrivateFyCipherCacheV2';
    const cache=(await strictStorageGet([cacheKey]))[cacheKey],bound=cache?.scope===scope&&cache.cloudAccount===state.accountId&&cache.deviceId===state.deviceId&&Number.isSafeInteger(cache.revision)&&cache.revision>=0;
    let cursor=bound?cache.revision:0,revision=0,complete=false,values=bound?{...cache.values}:{};
    for(let page=0;page<40;page++){
      const r=await api('/v1/sync?since='+cursor,{token:auth.token});revision=Number(r.revision);
      if(revision<cursor){cursor=0;values={};continue;}
      for(const [k,v] of Object.entries(r.changes||{}))if(k===key||k.startsWith(key+'_'))values[k]=v;
      for(const k of r.deletedKeys||[])delete values[k];
      if(!r.hasMore){complete=true;break;}
      const next=Number(r.maxReturnedRevision);if(!Number.isFinite(next)||next<=cursor)throw Error('Incomplete private cloud read.');cursor=next;
    }
    if(!complete)throw Error('Private cloud read exceeded page limit.');
    await requireScannerScope(scope,false);
    const value=values[key]??null;
    const saltOk=v=>/^[A-Za-z0-9+/=]{24}$/.test(v?.salt||'');
    const validChunk=v=>v&&/^[A-Za-z0-9+/=]{16}$/.test(v.iv||'')&&typeof v.cipher==='string'&&v.cipher.length<=48000&&/^[A-Za-z0-9+/=]+$/.test(v.cipher);
    const valid=(v,chunks)=>v&&saltOk(v)&&(v.version===1&&validChunk(v)||(v.version===2&&scannerUuid(v.id)&&Number.isInteger(v.count)&&v.count>=1&&v.count<=19||[3,4].includes(v.version)&&shardShape(v))&&Array.isArray(chunks)&&chunks.length===v.count&&chunks.every(validChunk));
    const chunks=[2,3,4].includes(value?.version)&&Number.isInteger(value.count)&&value.count>=1&&value.count<=19?Array.from({length:value.count},(_,i)=>values[chunkKey(i)]):[];
    if(value!==null&&!valid(value,chunks))throw Error('Unrecognized or incomplete private cloud snapshot; nothing overwritten.');
    if(!await storageSet({[cacheKey]:{scope,cloudAccount:state.accountId,deviceId:state.deviceId,revision,values}}))throw Error('Could not retain private ciphertext cache.');
    if(message.action==='read')return {ok:true,value,chunks,revision};
    if(manual){
      await verifyManual();
      if(!equalValue(value,message.expected))throw Error("Private snapshot changed; retry.");
      const base=manualPrivatePassphrase(message.passphrase),remote={manifest:value,chunks};
      const decoded=async()=>value?.version===1?privateFyValidate(scope,JSON.parse(new TextDecoder().decode(await privateCrypto("decrypt",await scannerDerive(base,scannerUn64(value.salt)),scannerUn64(value.iv),new TextEncoder().encode("qol-private-for-you-v1:"+scope),scannerUn64(value.cipher))))):await scannerDecrypt(scope,remote,base,"forYou");
      if(message.action==="read-decoded"){
        if(![3,4].includes(value?.version))throw Error("Incremental For You snapshot unavailable.");
        const result=await decoded();await verifyManual();return {ok:true,decoded:privateFyCausalPayload(result)};
      }
      if(message.action==="convert-format"){
        if(!value||!["legacy","incremental","causal"].includes(message.format))throw Error("Private snapshot or conversion format is invalid.");
        const previous=await decoded(),snapshot=privateFyCausalPayload(previous);
        await verifyManual();
        const target=message.format==="causal"?4:message.format==="incremental"?3:2;
        if(value.version===target)return {ok:true,unchanged:true};
        if(value.version===4)throw Error("Causal history downgrade is disabled on Android.");
        legacyRecovery=target===2;
        const encrypted=target===4?await shardEncrypt(scope,await privateFyCausalBuild(scope,snapshot,null),base,"forYouCausal",remote):legacyRecovery?await scannerEncrypt(scope,snapshot,base,"forYou"):await shardEncrypt(scope,snapshot,base,"forYou",remote);
        causalInternal=target===4;
        message={...message,action:"write",value:{...encrypted.manifest,version:target},chunks:encrypted.chunks};
      }else{
        if(value?.version===4)throw Error("Use automatic private sync to reconcile causal records.");
        if(value)await decoded();
        const snapshot=privateFyValidate(scope,message.snapshot);
        if(!snapshot)throw Error("No private profile snapshot.");
        const encrypted=await shardEncrypt(scope,snapshot,base,"forYou",remote);
        message={...message,action:"write",value:encrypted.manifest,chunks:encrypted.chunks};
      }
      await verifyManual();
    }
    if(message.action!=='write'||!valid(message.value,message.chunks)||!equalValue(value,message.expected)||(value?.version===4&&message.value.version!==4||value?.version===3&&message.value.version<3&&!legacyRecovery)||message.value.version===4&&!causalInternal)throw Error('Cloud snapshot changed or is invalid; reopen and retry.');
    const latest=await getSyncContext();
    if(latest.state.accountId!==state.accountId||latest.state.deviceId!==state.deviceId||latest.auth.token!==auth.token||latest.state.paused||!await cloudProviderSelected()||(await strictStorageGet([consentKey]))[consentKey]!==true)throw Error('Sync account or consent changed.');
    await requireScannerScope(scope,false);
    const next=message.value,count=[2,3,4].includes(next.version)?next.count:0,changes={[key]:next};
    for(let i=0;i<count;i++)if(!equalValue(chunks[i],message.chunks[i]))changes[chunkKey(i)]=message.chunks[i];
    const deletedKeys=Array.from({length:Math.max(0,([2,3,4].includes(value?.version)?value.count:0)-count)},(_,i)=>chunkKey(count+i));
    if(manual)await verifyManual();
    await api('/v1/sync',{method:'POST',token:auth.token,body:{changes,deletedKeys,baseRevision:revision}});
    return {ok:true};
  }


  // Private For You automatic reconciliation uses the existing encrypted snapshot
  // transport. Only an authenticated native tab can request it, and that tab
  // applies downloads under its existing profile/review locks.
  const privateFyConfigKey=scope=>"dsqPrivateForYouAutoV1:"+scope;
  const privateFyConsentKey=scope=>"dsqPrivateForYouSyncConsentV1:"+scope;
  const privateFyVaultId=c=>"for-you:"+scannerVaultId(c);
  const privateFyStable=v=>Array.isArray(v)?v.map(privateFyStable):v&&typeof v==="object"?Object.fromEntries(Object.keys(v).sort().map(k=>[k,privateFyStable(v[k])])):v;
  async function privateFyDigest(v){return v===null?"":Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(JSON.stringify(privateFyStable(v))))),b=>b.toString(16).padStart(2,"0")).join("");}
  function privateFyValidate(scope,v){
    if(v===null)return null;
    if(v?.version!==1||v.account!==scope||v.profiles?.version!==1||!v.profiles.profiles||Array.isArray(v.profiles.profiles)||typeof v.profiles.profiles!=="object"||!Object.hasOwn(v.profiles.profiles,v.profiles.selected)||Object.keys(v.profiles.profiles).length>30||Object.values(v.profiles.profiles).some(p=>!p||typeof p!=="object"||Array.isArray(p)||typeof p.name!=="string")||v.reviews?.version!==1||!v.reviews.records||Array.isArray(v.reviews.records)||typeof v.reviews.records!=="object"||Object.keys(v.reviews.records).length>5000||Object.entries(v.reviews.records).some(([id,r])=>r?.kind!=="chatbot"||!scannerUuid(r.id)||id!=="chatbot:"+r.id))throw Error("Invalid private For You snapshot; existing data retained.");
    if(JSON.stringify(v).length>2000000)throw Error("Private For You snapshot exceeds the local safety limit.");
    return v;
  }
  function privateFyRecordMap(v){
    if(!v)return null;
    const records=new Map([["selected",v.profiles.selected]]);
    for(const [id,p] of Object.entries(v.profiles.profiles))records.set("p:"+id,p);
    for(const [id,r] of Object.entries(v.reviews.records))records.set("r:"+id,r);
    return records;
  }
  // Version 4 adds an authenticated, durable operation identity for every
  // live record and deletion. No wall-clock ordering or tombstone expiry.
  const privateFyCausalPayload=v=>v?{version:v.version,account:v.account,profiles:v.profiles,reviews:v.reviews}:null;
  const privateFyCausalKey=k=>k==="selected"||/^p:.{1,200}$/u.test(k)||k.startsWith("r:chatbot:")&&scannerUuid(k.slice(10));
  async function privateFyCausalValidate(scope,v){
    const payload=privateFyValidate(scope,privateFyCausalPayload(v)),ops=v?.causal?.records;
    if(!payload||v?.causal?.version!==1||!ops||typeof ops!=="object"||Array.isArray(ops)||Object.keys(ops).length>15031)throw Error("Invalid causal record history.");
    const rows=privateFyRecordMap(payload);
    for(const [k,op] of Object.entries(ops)){
      if(!privateFyCausalKey(k)||!scannerUuid(op?.rev)||typeof op.deleted!=="boolean"||op.deleted===rows.has(k)||op.deleted&&k==="selected"||op.deleted&&op.hash!==""||!op.deleted&&!/^[a-f0-9]{64}$/.test(op.hash))throw Error("Invalid causal record operation.");
    }
    for(const [k,row] of rows)if(!Object.hasOwn(ops,k)||ops[k].hash!==await privateFyDigest(row))throw Error("Causal record hash mismatch.");
    return {...payload,causal:{version:1,records:ops}};
  }
  async function privateFyCausalBuild(scope,payload,prior){
    const rows=privateFyRecordMap(payload),old=prior?.causal?.records||{},ops=Object.create(null);
    for(const k of new Set([...Object.keys(old),...rows.keys()])){
      const hash=rows.has(k)?await privateFyDigest(rows.get(k)):"",before=Object.hasOwn(old,k)?old[k]:null;
      ops[k]=before&&before.hash===hash?before:{rev:crypto.randomUUID(),deleted:!rows.has(k),hash};
    }
    return privateFyCausalValidate(scope,{...payload,causal:{version:1,records:ops}});
  }
  async function privateFyCausalReconcile(scope,local,remote,base,mode){
    const payload=privateFyCausalPayload(remote),rd=await privateFyDigest(payload),ld=await privateFyDigest(local);
    if(!base?.causal){
      // A newly enrolled or legacy device must not resurrect unknown history.
      if(ld===rd||mode!=="upload"&&(!local||base?.digest===ld&&!privateFyUnverifiedResurrection(local,payload,base)))return {snapshot:remote,payload,changed:false};
      return null;
    }
    if(!local)return null;
    const ops=remote.causal.records,prior=base.causal,l=privateFyRecordMap(local),r=privateFyRecordMap(payload),merged=new Map();
    if(base.version!==1||typeof prior!=="object"||Array.isArray(prior)||!base.records||Object.entries(prior).some(([k,op])=>!privateFyCausalKey(k)||!scannerUuid(op?.rev)||typeof op.deleted!=="boolean"||(op.deleted?(!op||op.hash!==""||Object.hasOwn(base.records,k)):op.hash!==base.records[k]))||Object.keys(base.records).some(k=>!Object.hasOwn(prior,k)))return null;
    const keys=new Set([...Object.keys(prior),...Object.keys(ops),...l.keys()]);
    if(keys.size>15031)return null;
    for(const k of keys){
      const before=Object.hasOwn(prior,k)?prior[k]:null,after=Object.hasOwn(ops,k)?ops[k]:null;
      if(before&&(!after||before.rev===after.rev&&before.hash!==after.hash))return null;
      const bh=before?.hash||"",lh=l.has(k)?await privateFyDigest(l.get(k)):"",rh=after?.hash||"";
      const lc=lh!==bh,rc=(before?.rev||"")!==(after?.rev||"");
      // Re-adds after an acknowledged tombstone require manual review.
      if(before?.deleted&&lc&&lh||lc&&rc&&lh!==rh)return null;
      const selected=lc?l:r;
      if(selected.has(k))merged.set(k,selected.get(k));
    }
    const next={version:1,account:scope,profiles:{version:1,selected:merged.get("selected"),profiles:Object.fromEntries([...merged].filter(([k])=>k.startsWith("p:")).map(([k,v])=>[k.slice(2),v]))},reviews:{version:1,records:Object.fromEntries([...merged].filter(([k])=>k.startsWith("r:")).map(([k,v])=>[k.slice(2),v]))}};
    try{privateFyValidate(scope,next);}catch{return null;}
    const digest=await privateFyDigest(next);
    if(mode==="receive"&&digest!==rd||mode==="upload"&&digest!==ld)return null;
    return {snapshot:digest===rd?remote:await privateFyCausalBuild(scope,next,remote),payload:next,changed:digest!==rd};
  }
  async function privateFyRecordLedger(v,digest,previous=null){
    const records=privateFyRecordMap(v);
    if(!records||!digest)return null;
    const pairs=await Promise.all([...records].map(async ([k,value])=>[k,await privateFyDigest(value)]));
    const present=Object.fromEntries(pairs),deleted=new Set(Array.isArray(previous?.deleted)?previous.deleted:[]);
    for(const key of Object.keys(previous?.records||{}))if(!Object.hasOwn(present,key)&&key!=="selected")deleted.add(key);
    for(const key of Object.keys(present))deleted.delete(key);
    if(deleted.size>10000)throw Error("Private deletion history limit reached; explicit reconciliation required.");
    return {version:1,digest,records:present,deleted:[...deleted].sort()};
  }
  async function privateFyThreeWay(scope,local,remote,base){
    if(!local||!remote||base?.version!==1||!base.records||Object.keys(base.records).length>5031)return null;
    const l=privateFyRecordMap(local),r=privateFyRecordMap(remote),keys=new Set([...Object.keys(base.records),...l.keys(),...r.keys()]);
    if(keys.size>10061)return null;
    const hashes=await Promise.all([...keys].map(async k=>[k,l.has(k)?await privateFyDigest(l.get(k)):"",r.has(k)?await privateFyDigest(r.get(k)):""]));
    const merged=new Map();
    for(const [k,lh,rh] of hashes){
      const prior=Object.hasOwn(base.records,k)?base.records[k]:"";
      if(prior!==""&&!/^[a-f0-9]{64}$/.test(prior))return null;
      let side;
      if(lh===rh||rh===prior)side=l;
      else if(lh===prior)side=r;
      else return null;
      if(side.has(k))merged.set(k,side.get(k));
    }
    const value={version:1,account:scope,profiles:{version:1,selected:merged.get("selected"),profiles:Object.fromEntries([...merged].filter(([k])=>k.startsWith("p:")).map(([k,v])=>[k.slice(2),v]))},reviews:{version:1,records:Object.fromEntries([...merged].filter(([k])=>k.startsWith("r:")).map(([k,v])=>[k.slice(2),v]))}};
    try{return privateFyValidate(scope,value);}catch{return null;}
  }
  function privateFyUnverifiedResurrection(local,remote,base){
    if(!local||!remote||!Array.isArray(base?.deleted))return false;
    const l=privateFyRecordMap(local),r=privateFyRecordMap(remote);
    // A legacy or stale device can resend a record after its deletion was
    // acknowledged here. Absence of causal metadata cannot prove a re-add.
    return base.deleted.some(key=>key!=="selected"&&!l.has(key)&&r.has(key));
  }
  function privateFyDecision(local,remote,last,mode){
    if(local===remote)return "equal";
    if(!last){if(!local&&remote)return mode==="upload"?"conflict":"download";if(local&&!remote)return mode==="receive"?"conflict":"upload";return "conflict";}
    if(local===last&&remote!==last&&remote&&mode!=="upload")return "download";
    if(remote===last&&local!==last&&local&&mode!=="receive")return "upload";
    return "conflict";
  }
  async function privateFyAuto(message,sender){
    if(IS_ANDROID_OPTIONS)throw Error('Private For You requires the main WebView.');await requireScannerScope(String(message.scope||''),message.action==='configure');
    const scope=String(message.scope||"");if(!scannerScope(scope))throw Error("Invalid account scope.");
    const {state,auth}=await getSyncContext(),key=privateFyConfigKey(scope),consent=privateFyConsentKey(scope),data=await strictStorageGet([key,consent,SCANNER_RECEIPT]),old=data[key];
    const matches=c=>c?.scope===scope&&c.cloudAccount===state.accountId&&c.deviceId===state.deviceId;
    if(message.action==="disable"){if(matches(old))await scannerVault("delete",privateFyVaultId(old));await storageRemove([key]);return {ok:true,enabled:false};}
    if(message.action==="status")return {ok:true,enabled:data[consent]===true&&matches(old),mode:old?.mode||"both",interval:old?.interval||30,lastCheckAt:matches(old)?old.lastCheckAt||0:0,lastSuccessAt:matches(old)?old.lastSuccessAt||0:0,message:matches(old)?old.message||"":""};
    if(data[consent]!==true||!state.accountId||!auth.token||state.paused||!state.automatic||!await cloudProviderSelected())throw Error("Enable separate private sync and link/unpause automatic QoL Cloud Sync.");
    if(message.action==="configure"){
      await requireScannerScope(scope,true);
      const pass=String(message.passphrase||"");if(pass.length<12||pass.length>512)throw Error("Enter the shared passphrase (12–512 characters).");
      const mode=["both","receive","upload"].includes(message.mode)?message.mode:"both",interval=[5,15,30,60,180,720].includes(Number(message.interval))?Number(message.interval):30;
      const c={version:1,scope,cloudAccount:state.accountId,deviceId:state.deviceId,mode,interval,lastDigest:matches(old)?old.lastDigest||"":"",baseLedger:matches(old)?old.baseLedger||null:null,pendingLedger:matches(old)?old.pendingLedger||null:null,pendingDigest:matches(old)?old.pendingDigest||null:null};
      const base={password:pass};
      // Do not replace the existing device key until the supplied passphrase
      // authenticates any existing cloud snapshot.
      const remote=await privateForYouTransport({scope,action:"read"},sender);
      if(remote.value?.version===1){
        const v=remote.value;
        privateFyValidate(scope,JSON.parse(new TextDecoder().decode(await privateCrypto("decrypt",await scannerDerive(base,scannerUn64(v.salt)),scannerUn64(v.iv),new TextEncoder().encode("qol-private-for-you-v1:"+scope),scannerUn64(v.cipher)))));
      }else if(remote.value)await scannerDecrypt(scope,{manifest:remote.value,chunks:remote.chunks},base,"forYou");
      await requireScannerScope(scope,false);
      const fresh=await getSyncContext();
      if(!matches(c)||fresh.state.accountId!==state.accountId||fresh.state.deviceId!==state.deviceId||fresh.auth.token!==auth.token||fresh.state.paused||(await strictStorageGet([consent]))[consent]!==true)throw Error("Private sync enrollment changed.");
      await scannerVault("put",privateFyVaultId(c),base);
      if(!await storageSet({[key]:c}))throw Error("Private sync enrollment could not be saved.");
      return {ok:true,enabled:true,mode,interval};
    }
    if(!matches(old))return {ok:true,enabled:false};
    if(message.action==="ack"){
      if(!/^[a-f0-9]{64}$/.test(message.digest||"")||old.pendingDigest!==message.digest)throw Error("Private sync receipt changed.");
      const profileKey="dsqRecommendationPrefsV1:"+scope,reviewKey="dsqPrivateReviewsV1:"+scope;
      const saved=await strictStorageGet([profileKey,reviewKey,key,consent]);
      const records=Object.fromEntries(Object.entries(saved[reviewKey]?.records||{}).filter(([id,r])=>r?.kind==="chatbot"&&scannerUuid(r.id)&&id==="chatbot:"+r.id));
      const actual=privateFyValidate(scope,{version:1,account:scope,profiles:saved[profileKey],reviews:{version:1,records}});
      if(saved[consent]!==true||!matches(saved[key])||saved[key].pendingDigest!==message.digest||await privateFyDigest(actual)!==message.digest)throw Error("Private snapshot save is unconfirmed; receipt retained for retry.");
      await requireScannerScope(scope,false);
      if(!await storageSet({[key]:{...saved[key],lastDigest:message.digest,baseLedger:saved[key].pendingLedger||saved[key].baseLedger||null,pendingLedger:null,pendingDigest:null,lastSuccessAt:now(),message:"Private snapshot received."}}))throw Error("Private receipt could not be saved.");
      return {ok:true};
    }
    if(message.action!=="reconcile")throw Error("Unknown private For You sync action.");
    if(!message.force&&now()-(old.lastCheckAt||0)<old.interval*60000)return {ok:true,skipped:true,message:old.message||"Private sync waiting for next interval."};
    const base=await scannerVault("get",privateFyVaultId(old));if(!base)throw Error("Private key unavailable; re-enter your passphrase.");
    const checkpoint=async patch=>{if(!await storageSet({[key]:{...old,...patch,lastCheckAt:now()}}))throw Error("Private sync state could not be saved.");};
    const verify=async()=>{await requireScannerScope(scope,false);const latest=await getSyncContext(),d=await strictStorageGet([key,consent]);if(latest.state.accountId!==state.accountId||latest.state.deviceId!==state.deviceId||latest.auth.token!==auth.token||latest.state.paused||!latest.state.automatic||d[consent]!==true||!matches(d[key])||d[key].mode!==old.mode||!await cloudProviderSelected())throw Error("Private sync account or consent changed.");};
    try{
      const local=privateFyValidate(scope,message.snapshot??null),ld=await privateFyDigest(local),r=await privateForYouTransport({scope,action:"read"},sender),aad=new TextEncoder().encode("qol-private-for-you-v1:"+scope);
      let remote=null;
      if([2,3,4].includes(r.value?.version)){remote=await scannerDecrypt(scope,{manifest:r.value,chunks:r.chunks},base,"forYou");}else if(r.value){const v=r.value;remote=privateFyValidate(scope,JSON.parse(new TextDecoder().decode(await privateCrypto("decrypt",await scannerDerive(base,scannerUn64(v.salt)),scannerUn64(v.iv),aad,scannerUn64(v.cipher)))));}
      if(r.value?.version===4){
        const source=await strictStorageGet(["dsqRecommendationPrefsV1:"+scope,"dsqPrivateReviewsV1:"+scope]);
        if(old.baseLedger?.causal&&(!source["dsqRecommendationPrefsV1:"+scope]||!source["dsqPrivateReviewsV1:"+scope]&&Object.keys(old.baseLedger.records||{}).some(k=>k.startsWith("r:")))){
          const message="A previously present local private store is missing. Restore or review before reconciling deletions.";await verify();await checkpoint({message});return {ok:true,conflict:true,message};
        }
        const envelope={manifest:r.value,chunks:r.chunks},result=await privateFyCausalReconcile(scope,local,remote,old.baseLedger,old.mode);
        await verify();
        if(!result){const message="Causal private records conflict; local and cloud data retained.";await checkpoint({message});return {ok:true,conflict:true,message};}
        if(result.changed){
          const encrypted=await shardEncrypt(scope,result.snapshot,base,"forYouCausal",envelope);await verify();
          await privateForYouTransport({scope,action:"write",expected:r.value,value:encrypted.manifest,chunks:encrypted.chunks},sender,true);
          const confirmed=await privateForYouTransport({scope,action:"read"},sender);if(!equalValue(confirmed.value,encrypted.manifest))throw Error("Causal For You write not confirmed.");await scannerDecrypt(scope,{manifest:confirmed.value,chunks:confirmed.chunks},base,"forYou");
        }
        const digest=await privateFyDigest(result.payload),ledger={...await privateFyRecordLedger(result.payload,digest,old.baseLedger),causal:result.snapshot.causal.records};
        await verify();
        if(digest!==ld){await checkpoint({pendingDigest:digest,pendingLedger:ledger,message:"Causal snapshot received; awaiting local save."});return {ok:true,download:result.payload,digest};}
        await checkpoint({lastDigest:digest,baseLedger:ledger,pendingLedger:null,pendingDigest:null,lastSuccessAt:now(),message:"Causal private records verified."});return {ok:true,message:"Causal private records verified."};
      }
      if(old.baseLedger?.causal)throw Error("Causal private history missing or downgraded; existing copies retained.");
      if(privateFyUnverifiedResurrection(local,remote,old.baseLedger)){
        const message="A deleted private record reappeared without verified causal history; review before changing data.";await verify();await checkpoint({message});return {ok:true,conflict:true,message};
      }
      const rd=await privateFyDigest(remote),decision=privateFyDecision(ld,rd,old.lastDigest||"",old.mode);
      await verify();
      if(decision==="conflict"){await checkpoint({message:"Different local and cloud snapshots. Resolve using manual upload/download; nothing overwritten."});return {ok:true,conflict:true,message:"Private sync conflict; local and cloud data retained."};}
      if(decision==="download"){await checkpoint({pendingDigest:rd,pendingLedger:await privateFyRecordLedger(remote,rd,old.baseLedger),message:"Encrypted snapshot received; awaiting local save."});return {ok:true,download:remote,digest:rd};}
      if(decision==="upload"){
        let payload;
        const plain=new TextEncoder().encode(JSON.stringify(local));
        if(r.value?.version===3){
          const packed=await shardEncrypt(scope,local,base,"forYou",{manifest:r.value,chunks:r.chunks});
          payload={value:packed.manifest,chunks:packed.chunks};
        }else if(plain.length>34000){
          const packed=await scannerEncrypt(scope,local,base,"forYou");
          payload={value:{...packed.manifest,version:2},chunks:packed.chunks};
        }else{
          const salt=crypto.getRandomValues(new Uint8Array(16)),iv=crypto.getRandomValues(new Uint8Array(12)),cipher=scannerB64(await privateCrypto("encrypt",await scannerDerive(base,salt),iv,aad,plain));
          payload={value:{version:1,salt:scannerB64(salt),iv:scannerB64(iv),cipher}};
        }
        await verify();await privateForYouTransport({scope,action:"write",expected:r.value,...payload},sender);
      }
      await checkpoint({lastDigest:ld,baseLedger:await privateFyRecordLedger(local,ld,old.baseLedger),pendingLedger:null,pendingDigest:null,lastSuccessAt:now(),message:decision==="upload"?"Private snapshot uploaded.":"Private data up to date."});return {ok:true,message:decision==="upload"?"Private snapshot uploaded.":"Private data up to date."};
    }catch(e){await verify().then(()=>checkpoint({message:"Private sync failed; saved snapshots retained."})).catch(()=>{});throw e;}
  }


  // A local, read-only review of the cached ledger. No automatic acceptance,
  // no remote mutation, and no list reset. Explicit re-blocks use the same CAS.
  async function blockedReviewRows() {
    const {state,auth,prefs}=await getSyncContext();
    if(!state.accountId||!auth.token||prefs.listModes.blockedBots==="off")throw Error("Enable Blocked sync on this device before reviewing its journal.");
    const scope="blockedBots",iKey=GRANULAR_PREFIX+"blockedBotIds",nKey=GRANULAR_PREFIX+"blockedBotNames";
    const data=await storageGet([scope,iKey,nKey,LIST_LEDGER_KEY]);
    requireListShape(scope,data[scope],true);
    if(data[iKey]!==undefined&&!Array.isArray(data[iKey])||data[nKey]!==undefined&&!Array.isArray(data[nKey]))throw Error("Blocked mirrors unavailable");
    requireListShape(scope,{ids:data[iKey]||[],names:data[nKey]||[]});
    const rawLedger=data[LIST_LEDGER_KEY];
    if(rawLedger!==undefined&&(!cloudObject(rawLedger)||rawLedger.version!==1||["local","cloud","lastIds","dirty"].some(k=>!cloudObject(rawLedger[k]))))throw Error("Invalid Cloud Sync ledger");
    const ledger=normalizeListLedger(rawLedger);
    if(ledger.local[scope]!==undefined&&!cloudObject(ledger.local[scope]))throw Error("Invalid blocked operations");
    if(ledger.dirty[scope]!==undefined&&!Array.isArray(ledger.dirty[scope]))throw Error("Invalid blocked journal shards");
    const prior=ledger.lastIds[scope]||[];
    if(!Array.isArray(prior)||!prior.every(validListMember))throw Error("Blocked journal baseline invalid");
    const primary=new Set(listIds(data[scope],scope));
    const mirror=new Set(listIds({ids:data[iKey],names:data[nKey]},scope));
    const actual=new Set([...primary,...mirror]);
    const best=new Map(Object.entries(ledger.local[scope]||{}));
    for(const [key,row] of Object.entries(ledger.cloud||{})){
      if(parseListDataKey(key)?.scope!==scope||!Array.isArray(row?.entries))continue;
      for(const [id,stamp,enabled] of row.entries){
        if(validListMember(id)&&validJournalOp([stamp,enabled]))best.set(id,chooseListOp(best.get(id),[stamp,enabled]));
      }
    }
    const rows=[];
    for(const id of new Set([...actual,...prior])){
      const op=best.get(id);
      const reasons=[];
      if(!actual.has(id)&&(!validJournalOp(op)||op[1]!==0))reasons.push("previously observed; missing locally");
      if(actual.has(id)&&validJournalOp(op)&&op[1]===0)reasons.push("local block conflicts with removal");
      if(actual.has(id)&&!validJournalOp(op))reasons.push("no verified journal operation");
      if(primary.has(id)!==mirror.has(id))reasons.push("primary/mirror disagreement");
      if(!reasons.length)continue;
      const label=data[scope]?.meta?.[id]?.name;
      rows.push({id,label:typeof label==="string"?label.slice(0,120):"",reason:reasons.join("; ")});
    }
    return rows.sort((a,b)=>a.id.localeCompare(b.id));
  }
  async function reviewBlockedRecords(message){
    const rows=await blockedReviewRows();
    const start=Math.min(rows.length,Math.max(0,Math.trunc(Number(message.offset)||0)));
    return {ok:true,total:rows.length,offset:start,rows:rows.slice(start,start+40)};
  }
  async function confirmReviewedBlocks(message){
    const ids=message.members;
    if(!Array.isArray(ids)||!ids.length||ids.length>40||new Set(ids).size!==ids.length||
        !ids.every(id=>typeof id==="string"&&(id.startsWith("name:")?validListMember(id):/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(id))))throw Error("Invalid review selection");
    const available=new Set((await blockedReviewRows()).map(row=>row.id));
    if(!ids.every(id=>available.has(id)))throw Error("Review changed; refresh before confirming.");
    if(!window.confirm("Keep or restore "+ids.length+" individually selected blocks? This never approves removals. Your current upload direction still applies."))return {ok:false,cancelled:true};
    const result=await mutateAndroidBlockedRecords({type:"DS_BLOCKED_BOT_ADD_RECORDS",
      ids:ids.filter(id=>!id.startsWith("name:")),names:ids.filter(id=>id.startsWith("name:")).map(id=>id.slice(5))});
    return result?.ok?{ok:true,count:ids.length}:result;
  }

  async function blockedQuarantineReview(confirmation = "") {
    const {state, auth, prefs} = await getSyncContext();
    const scope = "blockedBots", key = LIST_SOURCES[scope].storage;
    if (!state.accountId || !auth.token || !listMayDownload(prefs, scope)) throw Error("Enable blocked-list downloads on a linked device before reviewing.");
    if (!await cloudProviderSelected()) throw Error("QoL Cloud is not selected.");
    const original = await readListLedger();
    const local = (await storageGet([key]))[key];
    requireLocalListShape(scope, local);
    const ids = listIds(local, scope);
    // Fetch from the last confirmed list revision, not a settings cursor.
    // Keep this candidate ledger in memory until the complete read succeeds.
    const ledger = normalizeListLedger(JSON.parse(JSON.stringify(original)));
    for(const [id,ops] of Object.entries(listOperationSets(ledger,scope))){const parents=observedBlockParents(ledger,id,ops);if(parents.length)ledger.blockSeen[id]=parents;}
    let cursor = state.lastListRevision, complete = false;
    for (let page = 0; page < 40; page++) {
      const result = await api(`/v1/sync?since=${encodeURIComponent(cursor)}`, {token:auth.token});
      if(!cloudObject(result.changes)||!Array.isArray(result.deletedKeys)||!Number.isSafeInteger(result.revision)||result.revision<cursor)throw Error("Invalid cloud review page");
      for (const [name, value] of Object.entries(result.changes || {})) {
        if (parseListDataKey(name)?.scope === scope) ledger.cloud[name] = value;
      }
      for (const name of result.deletedKeys || []) if (parseListDataKey(name)?.scope === scope) delete ledger.cloud[name];
      if (!result.hasMore) { complete = true; break; }
      const next = Number(result.maxReturnedRevision || 0);
      if (next <= cursor) throw Error("Cloud list review did not advance");
      cursor = next;
    }
    if (!complete) throw Error("Cloud list review incomplete; local data retained");
    rememberBlockedParents(ledger);
    const best = bestListOperations(ledger, scope);
    const sets=listOperationSets(ledger,scope);
    const affected = ids.filter(id => (sets[id]||[]).some(op=>op[1]===0) && (!removalProof(best[id]) || !observedBlockParents(ledger,id,sets[id]||[]).every(t=>best[id][2].parents.includes(t))));
    // Bind an explicit decision to exact membership and the observed removal
    // revisions. The digest is local; no additional private values are uploaded.
    const review = await privateFyDigest([state.accountId,state.deviceId,ids,affected.map(id=>[id,best[id]])]);
    const latest = await getSyncContext();
    const check = await storageGet([key, LIST_LEDGER_KEY]);
    if (latest.state.accountId !== state.accountId || latest.state.deviceId !== state.deviceId ||
        latest.auth.token !== auth.token || !equalValue(latest.prefs,prefs) ||
        !equalValue(check[key],local) || !equalValue(normalizeListLedger(check[LIST_LEDGER_KEY]),original)) {
      throw Error("Local list or sync ownership changed during review; retry.");
    }
    if (!confirmation) return {ok:true,count:affected.length,canKeep:listMayUpload(prefs,scope),review};
    if (!listMayUpload(prefs,scope)) throw Error("Receive-only devices cannot publish retained blocks. Review on a sharing device.");
    if (confirmation !== review || affected.length < 1) throw Error("Quarantine changed or no longer applies. Review again before continuing.");
    const ops = ledger.local[scope] ||= {};
    const dirty = new Set(ledger.dirty[scope] || []);
    for (const id of affected) {
      const stamp = Math.max(now(), Number(best[id][0]) + 1);
      if (!Number.isSafeInteger(stamp) || stamp > now() + 86400000) throw Error("Cloud operation has an implausible future revision; local data retained.");
      ops[id] = [stamp, 1, {kind:"block",rev:randomUuid()}];
      dirty.add(listShard(id));
    }
    ledger.dirty[scope] = [...dirty];
    ledger.due[scope] = now();
    // Never remove local entries or acknowledge a cloud upload here.
    await compareCloudStorage({[key]:local,[LIST_LEDGER_KEY]:check[LIST_LEDGER_KEY]??null},{[LIST_LEDGER_KEY]:ledger});
    if (!equalValue(await readListLedger(),ledger)) throw Error("Retained block journal could not be verified");
    await armAndroidListUpload();
    return {ok:true,count:affected.length,message:"Retained blocks journaled. Use Sync now to publish and verify them."};
  }

  async function mutateAndroidBlockedRecords(message) {
    if(!syncForeground())return {ok:false,error:"foreground-tab-required"};
    const add=message.type==="DS_BLOCKED_BOT_ADD_RECORDS";
    if(!Array.isArray(message.ids)||!Array.isArray(message.names)||message.ids.length+message.names.length>10000||
        !message.ids.every(v=>typeof v==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(v))||
        !message.names.every(v=>typeof v==="string"&&v.trim()&&v.length<=120&&!/[\x00-\x1f]/.test(v)))return {ok:false,error:"invalid-block-selection"};
    const ids=new Set(message.ids.map(v=>v.toLowerCase())),names=new Set(message.names.map(v=>v.trim().toLowerCase()));
    const primary="blockedBots",iKey=GRANULAR_PREFIX+"blockedBotIds",nKey=GRANULAR_PREFIX+"blockedBotNames";
    const keys=[primary,iKey,nKey,INDEX_KEY,LIST_LEDGER_KEY];
    return retryCloudConflict(async()=>{
      const data=await storageGet(keys),raw=data[primary];
      requireListShape(primary,raw,true);
      if(!ids.size&&!names.size){
        // No selection means no mutation, not a replacement of the store.
        return {ok:true,store:raw??{ids:[],names:[],meta:{}}};
      }
      for(const k of [iKey,nKey,INDEX_KEY])if(data[k]!==undefined&&!Array.isArray(data[k]))throw Error("Blocked list mirror unavailable");
      const before={ids:[...new Set([...(raw?.ids||[]),...(data[iKey]||[])])],names:[...new Set([...(raw?.names||[]),...(data[nKey]||[])])],meta:{...(raw?.meta||{})}};
      const next={...before,ids:add?[...new Set([...before.ids,...ids])]:before.ids.filter(id=>!ids.has(id.toLowerCase())),
        names:add?[...new Set([...before.names,...names])]:before.names.filter(n=>!names.has(n.trim().toLowerCase())),meta:{...before.meta}};
      if(add&&cloudObject(message.meta))for(const key of [...ids,...[...names].map(n=>"name:"+n)])if(Object.hasOwn(message.meta,key))next.meta[key]=message.meta[key];
      if(!add){requireSafeRemovalBatch(primary,before.ids.length+before.names.length,before.ids.length+before.names.length-next.ids.length-next.names.length);
        for(const key of [...ids,...names,...[...names].map(n=>"name:"+n)])delete next.meta[key];}
      const index=[...new Set([...(data[INDEX_KEY]||[]),"blockedBotIds","blockedBotNames"])].sort();
      const expected=Object.fromEntries(keys.map(k=>[k,data[k]??null]));
      const payload={[primary]:next,[iKey]:next.ids,[nKey]:next.names,[INDEX_KEY]:index};
      const {prefs,state}=await getSyncContext();
      if(prefs.listModes[primary]!=="off"&&(!data[LIST_LEDGER_KEY]?.cloudAccount||data[LIST_LEDGER_KEY].cloudAccount===state.accountId)){
        const ledger=normalizeListLedger(data[LIST_LEDGER_KEY] === undefined ? undefined : JSON.parse(JSON.stringify(data[LIST_LEDGER_KEY])));
        if(state.accountId)ledger.cloudAccount=state.accountId;
        const prior=listIds(before,primary),after=listIds(next,primary);
        // Do not convert missing historical entries to explicit removals.
        if(data[LIST_LEDGER_KEY]!==undefined&&(!cloudObject(data[LIST_LEDGER_KEY])||data[LIST_LEDGER_KEY].version!==1||["local","cloud","lastIds","dirty"].some(k=>!cloudObject(data[LIST_LEDGER_KEY][k]))))throw Error("Invalid Cloud Sync ledger");
        // A quarantined historical discrepancy must not prevent an explicit
        // local edit. Keep unresolved baseline members; never infer removals.
        if (ledger.lastIds[primary] !== undefined && (!Array.isArray(ledger.lastIds[primary]) ||
          !ledger.lastIds[primary].every(validListMember))) throw Error("Invalid blocked journal baseline");
        if (ledger.local[primary] !== undefined && !cloudObject(ledger.local[primary])) throw Error("Invalid blocked operations");
        if (ledger.dirty[primary] !== undefined && !Array.isArray(ledger.dirty[primary])) throw Error("Invalid blocked journal shards");
        if(needsCausalBlockedBridge(ledger)){
          if(!state.accountId)throw Error("Cloud account unavailable");
          causalBlockedEdit(ledger,prior,after,[...ids,...[...names].map(n=>"name:"+n)],add,prefs,state);
          payload[LIST_LEDGER_KEY]=ledger;
        }else{
        if(!Array.isArray(ledger.lastIds[primary]))reconcileListJournal(ledger,primary,prior);
        const priorSet=new Set(prior),afterSet=new Set(after);
        const baseline=new Set(ledger.lastIds[primary]);
        ledger.local[primary] ||= {};ledger.dirty[primary] ||= [];
        for(const [members,enabled] of [[after.filter(v=>!priorSet.has(v)||add&&(ids.has(v)||v.startsWith("name:")&&names.has(v.slice(5)))),1],[prior.filter(v=>!afterSet.has(v)),0]]){
          for(const id of members){
            ledger.local[primary][id]=[now(),enabled];
            if(enabled)baseline.add(id);else baseline.delete(id);
            const shard=listShard(id);if(!ledger.dirty[primary].includes(shard))ledger.dirty[primary].push(shard);
          }
        }
        ledger.lastIds[primary]=[...baseline].sort();payload[LIST_LEDGER_KEY]=ledger;
        }
      }
      await compareCloudStorage(expected,payload);
      const confirmed=await storageGet(Object.keys(payload));
      if(!Object.entries(payload).every(([key,value])=>equalValue(confirmed[key],value)))throw Error("Blocked record write not confirmed");
      return {ok:true,store:confirmed[primary]};
    });
  }

  async function handleAndroidSyncMessage(message) {
    const type = String(message?.type || "");
    if (["DS_BLOCKED_BOT_ADD_RECORDS","DS_BLOCKED_BOT_REMOVE_RECORDS"].includes(type)) return queued(()=>mutateAndroidBlockedRecords(message));
    if (type==="DS_QOL_SYNC_REVIEW_BLOCKED_QUARANTINE"||type==="DS_QOL_SYNC_KEEP_QUARANTINED_BLOCKS"){
      if(!IS_ANDROID_OPTIONS)throw Error("Review quarantined blocks in QoL Settings.");
      return queued(()=>blockedQuarantineReview(type==="DS_QOL_SYNC_KEEP_QUARANTINED_BLOCKS"?String(message.review||"invalid"):""));
    }
    if (!type.startsWith("DS_QOL_SYNC_")) {
      return { ok: false, error: "unknown_sync_action", message: "Unknown QoL sync action." };
    }
    switch (type) {
      case "DS_QOL_SYNC_SCANNER_VERIFY_ACCOUNT": {
        if(!IS_ANDROID_OPTIONS)throw Error("Open QoL Settings.");
        const receipt=await verifiedScannerAccount(true);
        if(!await storageSet({[SCANNER_RECEIPT]:receipt}))throw Error("Could not save verified account.");
        return {ok:true,receipt};
      }
      case "DS_QOL_SYNC_SCANNER_STATUS": if(!IS_ANDROID_OPTIONS)throw Error("Open QoL Settings.");return scannerStatus();
      case "DS_QOL_SYNC_SCANNER_CONFIGURE": if(!IS_ANDROID_OPTIONS)throw Error("Open QoL Settings.");return queued(()=>scannerConfigure(message));
      case "DS_QOL_SYNC_SCANNER_NOW": if(!IS_ANDROID_OPTIONS)throw Error("Open QoL Settings.");return queued(()=>autoScannerRun({explicit:true}));
      case "DS_QOL_SYNC_PRIVATE_SCANNER": return queued(()=>privateScannerTransport(message,null));
      case "DS_QOL_SYNC_PRIVATE_FOR_YOU_AUTO": return queued(()=>privateFyAuto(message,null));
      case "DS_QOL_SYNC_PRIVATE_FOR_YOU": return queued(()=>privateForYouTransport(message,null));
      case "DS_QOL_SYNC_STATUS": return status();
      case "DS_QOL_SYNC_INSPECT_CLOUD": return queued(() => inspectCloudStorageAndroid());
      case "DS_QOL_SYNC_REVIEW_BLOCKED": return queued(() => reviewBlockedRecords(message));
      case "DS_QOL_SYNC_CONFIRM_REVIEWED_BLOCKS": return queued(() => confirmReviewedBlocks(message));
      case "DS_QOL_SYNC_CREATE_ACCOUNT": return queued(() => createAccount(message.meta || {}));
      case "DS_QOL_SYNC_LINK_ACCOUNT": return queued(() => linkAccount(message.code, message.meta || {}, message.initialOptions || {}));
      case "DS_QOL_SYNC_CREATE_LINK_CODE": return queued(() => createLinkCode());
      case "DS_QOL_SYNC_NOW": return queued(() => syncNowInternal({ forceFullRecovery: !!message.forceFullRecovery, explicit: true }));
      case "DS_QOL_SYNC_UPLOAD": return queued(async()=>{try{if(!IS_ANDROID_OPTIONS||!window.confirm("Upload the selected local settings? Conflicting cloud settings may be replaced."))return {ok:false,message:"Upload canceled"};return await manualUpload();}catch(error){return recordFailure(error,"Upload stopped");}});
      case "DS_QOL_SYNC_DOWNLOAD": return queued(async()=>{try{if(!IS_ANDROID_OPTIONS||!window.confirm("Download selected cloud settings? Conflicting local settings may be replaced."))return {ok:false,message:"Download canceled"};return await manualDownload();}catch(error){return recordFailure(error,"Download stopped");}});
      case "DS_QOL_SYNC_SET_DEVICE_PREFS": return queued(() => setDevicePrefs(message.prefs || {}));
      case "DS_QOL_SYNC_LIST_DEVICES": return queued(() => listDevices());
      case "DS_QOL_SYNC_REVOKE_DEVICE": return queued(() => revokeDevice(message.deviceId));
      case "DS_QOL_SYNC_SET_PAUSED": return queued(() => setPaused(!!message.paused));
      case "DS_QOL_SYNC_DISCONNECT_LOCAL": return queued(() => disconnectLocal());
      default: return { ok: false, error: "unknown_sync_action", message: "Unknown QoL sync action." };
    }
  }

  // Host-specific review panel uses the existing Options card and native
  // bridge. Cached rows never leave the device; only explicit block operations
  // enter the ordinary sync journal, subject to the chosen direction.
  function mountAndroidBlockedReview(){
    const audit=document.getElementById("accountSyncCloudAuditResults");
    if(!audit||document.getElementById("dsAndroidBlockedReview"))return;
    const panel=document.createElement("details");panel.id="dsAndroidBlockedReview";panel.className="sub-card";
    const title=document.createElement("summary");title.textContent="Review unresolved Blocked entries (local)";
    const hint=document.createElement("p");hint.className="hint";hint.textContent="Review the cached journal after Sync now. Cloud inspection is read-only and does not replace this cache. Select blocks to keep or restore. No removal is automatically approved.";
    const controls=document.createElement("div");controls.className="button-row";
    const button=(label)=>{const b=document.createElement("button");b.type="button";b.textContent=label;controls.append(b);return b;};
    const load=button("Load review"),prev=button("Previous"),next=button("Next"),apply=button("Keep selected blocks");
    const status=document.createElement("p");status.setAttribute("role","status");
    const list=document.createElement("div");
    let offset=0,total=0,loading=false;
    const selected=()=>[...list.querySelectorAll("input:checked")].map(el=>el.value);
    const refreshButtons=()=>{load.disabled=loading;prev.disabled=loading||offset===0;next.disabled=loading||offset+40>=total;apply.disabled=loading||selected().length===0;};
    const run=async(start=0)=>{
      if(loading)return;loading=true;refreshButtons();status.textContent="Reading local journal…";list.replaceChildren();
      try{
        const r=await handleAndroidSyncMessage({type:"DS_QOL_SYNC_REVIEW_BLOCKED",offset:start});
        if(!r?.ok)throw Error(r?.message||r?.error||"Review unavailable");
        total=r.total;offset=r.offset;status.textContent=total?(`${offset+1}–${offset+r.rows.length} of ${total} unresolved entries in the cached journal.`):"No unresolved entries in the cached journal; this does not confirm live cloud sync.";
        for(const row of r.rows){
          const label=document.createElement("label");label.className="row";
          const check=document.createElement("input");check.type="checkbox";check.value=row.id;
          const text=document.createElement("span");text.textContent=(row.label?row.label+" · ":"")+row.id+" — "+row.reason;
          label.append(check,text);list.append(label);
        }
      }catch(e){total=0;offset=0;status.textContent=String(e?.message||e);}
      finally{loading=false;refreshButtons();}
    };
    load.onclick=()=>run(0);prev.onclick=()=>run(Math.max(0,offset-40));next.onclick=()=>run(offset+40);
    list.onchange=refreshButtons;
    apply.onclick=async()=>{
      const members=selected();if(!members.length||loading)return;loading=true;refreshButtons();
      try{const r=await handleAndroidSyncMessage({type:"DS_QOL_SYNC_CONFIRM_REVIEWED_BLOCKS",members});
        if(r?.cancelled)return;if(!r?.ok)throw Error(r?.message||r?.error||"Block confirmation failed");
        status.textContent="Selected blocks saved locally. Refresh review or run Sync now when ready.";
        list.replaceChildren();total=0;offset=0;
      }catch(e){status.textContent=String(e?.message||e);}finally{loading=false;refreshButtons();}
    };
    panel.append(title,hint,controls,status,list);audit.after(panel);refreshButtons();
  }
  if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",mountAndroidBlockedReview,{once:true});
  else mountAndroidBlockedReview();

  window.__dsQolAndroidSyncHandleMessage = handleAndroidSyncMessage;
  console.log(`[DS Android Sync] ${ANDROID_SYNC_BUILD} installed (${IS_ANDROID_OPTIONS ? "options" : "main"})`);

  {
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
  }
  if (!IS_ANDROID_OPTIONS) {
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
        const scanner=(await storageGet([SCANNER_SYNC_CONFIG,SCANNER_SYNC_STATUS]));
        const config=scanner[SCANNER_SYNC_CONFIG];
        let scannerRemaining=Infinity;
        if(scannerConfigMatches(config,state)){
          await autoScannerRun().catch(()=>{});
          const recent=(await storageGet([SCANNER_SYNC_STATUS]))[SCANNER_SYNC_STATUS];
          scannerRemaining=Math.max(60000,(config.interval||15)*60000-(Date.now()-(recent?.lastCheckAt||Date.now())));
        }
        try {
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
        } finally { nextDelay=Math.min(nextDelay,scannerRemaining); }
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
