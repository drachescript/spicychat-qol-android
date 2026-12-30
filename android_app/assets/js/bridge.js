/**
 * bridge.js — Chrome Extension API shim for Flutter InAppWebView
 */
(() => {
  "use strict";

  if (window.__dsBridgeInstalled) return;
  window.__dsBridgeInstalled = true;

  window.__spicyChatQolAndroidApp = true;
  window.__spicyChatQolAndroidWebView = true;
  window.__spicyChatQolAndroidCapabilities = Object.freeze({
    dedicatedApp: true,
    singleWebView: true, // legacy desktop-helper compatibility flag
    retainedChatWebViews: true,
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
    nativeClipboard: true,
    generatedDownloadBridge: true
  });

  try {
    document.documentElement?.setAttribute("data-spicychat-qol-android", "1");
  } catch {}

  window.addEventListener('storage', event => {
    // A key name is enough to invalidate retained authentication state; never
    // forward old/new values, tokens, or account identifiers.
    if (!event.isTrusted) return; // Native invalidations must not echo.
    if (event.key === null || /firebase|(?:^|[-_:])auth(?:$|[-_:])|access.?token|id.?token/i.test(String(event.key))) {
      window.flutter_inappwebview?.callHandler('dsAndroidAuthStorageChanged').catch(() => {});
    }
  });
  const _storageListeners = [];
  const _runtimeMessageListeners = [];

  function emitStorageChanges(changes) {
    if (!changes || typeof changes !== "object" || !Object.keys(changes).length) return;
    for (const fn of [..._storageListeners]) {
      try { fn(changes, "local"); }
      catch (error) { console.warn("[DS Bridge] storage listener error", error); }
    }
  }

  // Key-only notifications are valid only for a retained runtime. In the
  // foreground never feed placeholder newValue fields to applyStorageChanges.
  window.__dsAndroidInvalidateStorageKeys = keys => {
    if (!Array.isArray(keys) || keys.length > 10000) return false;
    const lifecycle = window.DSQAndroidLifecycle;
    if (!lifecycle?.managed || lifecycle.canStart()) return false;
    const dirty = window.DragonScriptQoL?.androidDirtyStorageKeys;
    if (!(dirty instanceof Set)) return false;
    // Do not fabricate Chrome onChanged newValue fields. Other listeners
    // (notably account sync) require real committed values.
    for (const key of keys) if (typeof key === 'string') dirty.add(key);
    return true;
  };
  window.addEventListener('ds-qol-android-activity-v1', event => {
    if (window.top !== window) return;
    const r = event.detail, state = window.__dsAndroidTabLifecycle;
    if (!r || !state || r.schema !== 1 || r.instanceId !== state.instanceId ||
        r.tabId !== state.tabId || r.epoch !== state.epoch) return;
    const hint = {schema:1,instanceId:r.instanceId,tabId:r.tabId,epoch:r.epoch,
      generation:r.generation,chatExport:r.chatExport,observedAt:r.observedAt,expiresAt:r.expiresAt};
    window.flutter_inappwebview?.callHandler('dsAndroidActivityHint', hint).catch(() => {});
  });

  function storageReply(raw) {
    const value = typeof raw === 'string' ? JSON.parse(raw) : raw;
    if (value?.__dsAndroidStorageError === true) throw new Error(value.error || 'storage-read-failed');
    return value;
  }
  function storageResult(promise, callback) {
    if (typeof callback !== 'function') return promise;
    return promise.then(callback, error => {
      const previous = runtime.lastError;
      runtime.lastError = {message:String(error?.message || error)};
      try { callback(undefined); } finally { runtime.lastError = previous; }
    });
  }
  function parseStored(raw) {
    try { return typeof raw === "string" ? JSON.parse(raw) : (raw || {}); }
    catch { return {}; }
  }

  function valuesEqual(a, b) {
    if (a === b) return true;
    try { return JSON.stringify(a) === JSON.stringify(b); }
    catch { return false; }
  }

  function hiddenWrite(callback) {
    const state = window.__dsAndroidTabLifecycle;
    if (!state || (state.foreground && state.appVisible && !state.handoff)) return null;
    const error = new Error('foreground-tab-required');
    if (typeof callback === 'function') {
      return Promise.resolve().then(() => {
        const previous = window.chrome.runtime.lastError;
        window.chrome.runtime.lastError = {message:error.message};
        try { callback(); } finally { window.chrome.runtime.lastError = previous; }
      });
    }
    return Promise.reject(error);
  }
  window.__dsAndroidCloudCompareSet = async (expected,payload) => {
    const raw = await window.flutter_inappwebview.callHandler("androidCompareCloudStorage", JSON.stringify(expected), JSON.stringify(payload));
    const result = storageReply(raw);
    if (result?.ok !== true) throw Object.assign(Error(result?.error || "cloud-list-write-unconfirmed"),{code:result?.error || "cloud-list-write-unconfirmed"});
    emitStorageChanges(result.changes);
    return true;
  };
  const storageLocal = {
    get(keys, callback) {
      const promise = window.flutter_inappwebview
        .callHandler("storageGet", JSON.stringify(keys ?? null))
        .then(raw => {
          const value = storageReply(raw);
          if (!value || typeof value !== 'object' || Array.isArray(value)) throw Error('storage-read-failed');
          return value;
        });
      return storageResult(promise, callback);
    },

    set(obj, callback) {
      const rejected = hiddenWrite(callback);
      if (rejected) return rejected;
      // DS_ANDROID_STORAGE_FASTPATH_V060: one native hop instead of GET+SET.
      // Flutter computes the committed old/new delta and we still emit the
      // standard chrome.storage.onChanged notification (no skipped listeners).
      const next = obj && typeof obj === "object" ? obj : {};
      const promise = window.flutter_inappwebview
        .callHandler("storageSetWithChanges", JSON.stringify(next))
        .then(raw => {
          const result = parseStored(raw);
          if (result.ok !== true) throw new Error(result.error || 'Native storage write unconfirmed');
          emitStorageChanges(result.changes);
        })
        ;
      if (typeof callback === 'function') return promise.then(() => callback(), error => {
        const previous = runtime.lastError;
        runtime.lastError = {message:String(error?.message || error)};
        try { callback(); } finally { runtime.lastError = previous; }
      });
      return promise;
    },

    remove(keys, callback) {
      const rejected = hiddenWrite(callback);
      if (rejected) return rejected;
      const list = Array.isArray(keys)
        ? keys.map(String)
        : [String(keys ?? "")].filter(Boolean);
      const promise = storageLocal.get(list).then(before =>
        window.flutter_inappwebview
          .callHandler("storageRemove", JSON.stringify(list))
          .then(raw => {
            const result = parseStored(raw);
            if (result.ok !== true) throw new Error(result.error || 'Native remove unconfirmed');
            const changes = {};
            for (const key of list) {
              if (Object.prototype.hasOwnProperty.call(before || {}, key)) {
                changes[key] = { oldValue: before[key] };
              }
            }
            emitStorageChanges(changes);
          })
      );
      if (typeof callback === 'function') return promise.then(() => callback(), error => {
        const previous = runtime.lastError;
        runtime.lastError = {message:String(error?.message || error)};
        try { callback(); } finally { runtime.lastError = previous; }
      });
      return promise;
    },

    clear(callback) {
      const rejected = hiddenWrite(callback);
      if (rejected) return rejected;
      const promise = storageLocal.get(null).then(before =>
        window.flutter_inappwebview.callHandler("storageClear").then(raw => {
          const result = parseStored(raw);
          if (result.ok !== true) throw new Error(result.error || 'Native clear unconfirmed');
          const changes = {};
          for (const [key, oldValue] of Object.entries(before || {})) {
            changes[key] = { oldValue };
          }
          emitStorageChanges(changes);
        })
      );
      if (typeof callback === 'function') return promise.then(() => callback(), error => {
        const previous = runtime.lastError;
        runtime.lastError = {message:String(error?.message || error)};
        try { callback(); } finally { runtime.lastError = previous; }
      });
      return promise;
    },

    getBytesInUse(keys, callback) {
      const promise = window.flutter_inappwebview
        .callHandler("storageGetBytesInUse", JSON.stringify(keys ?? null))
        .then(raw => {
          const bytes = storageReply(raw);
          if (typeof bytes !== 'number' || !Number.isFinite(bytes) || bytes < 0) throw Error('storage-read-failed');
          return bytes;
        });
      return storageResult(promise, callback);
    },

    getKeys(callback) {
      // DS_ANDROID_V061_KEYLIST: native key enumeration avoids transferring large backups,
      // creator metadata and every other storage value to JavaScript.
      // Keep the old path as a compatibility fallback only.
      const promise = window.flutter_inappwebview.callHandler("storageGetKeys")
        .then(raw => {
          const keys = storageReply(raw);
          if (!Array.isArray(keys)) throw Error('storage-read-failed');
          return keys;
        });
      return storageResult(promise, callback);
    }
  };

  const storageOnChanged = {
    addListener(fn) {
      if (typeof fn === "function" && !_storageListeners.includes(fn)) {
        _storageListeners.push(fn);
      }
    },
    removeListener(fn) {
      const index = _storageListeners.indexOf(fn);
      if (index >= 0) _storageListeners.splice(index, 1);
    },
    hasListener(fn) {
      return _storageListeners.includes(fn);
    }
  };


  function invokeRuntimeListener(listener, message, sender) {
    return new Promise(resolve => {
      let settled = false;
      let timeoutId = 0;

      const finish = (handled, value) => {
        if (settled) return;
        settled = true;
        if (timeoutId) clearTimeout(timeoutId);
        resolve({ handled: !!handled, value });
      };

      const sendResponse = value => {
        finish(true, value);
      };

      let returned;
      try {
        returned = listener(message, sender, sendResponse);
      } catch (error) {
        console.warn("[DS Bridge] runtime message listener failed", error);
        finish(false, null);
        return;
      }

      if (returned && typeof returned.then === "function") {
        timeoutId = setTimeout(() => finish(false, null), 8000);
        Promise.resolve(returned)
          .then(value => {
            if (settled) return;
            if (value !== undefined) finish(true, value);
            else finish(false, null);
          })
          .catch(error => {
            console.warn("[DS Bridge] async runtime listener failed", error);
            finish(false, null);
          });
        return;
      }

      if (returned === true) {
        timeoutId = setTimeout(() => finish(false, null), 8000);
        return;
      }

      if (settled) return;

      if (returned !== undefined && returned !== false) {
        finish(true, returned);
        return;
      }

      finish(false, null);
    });
  }

  async function dispatchRuntimeMessage(message, sender = {}) {
    const listeners = [..._runtimeMessageListeners];
    // Requested diagnostics are read-only. Prefer the latest diagnostic
    // listener so earlier async listeners cannot stall the Settings reply.
    // Keep all other message ordering, writes and controls unchanged.
    // DS_ANDROID_V072_DIAGNOSTIC_DISPATCH: these read-only diagnostic probes
    // are owned by the latest QoL content runtime. Do not serially wait for
    // unrelated earlier listeners before checking readiness.
    if (message?.type === 'DS_GET_PAGE_DIAGNOSTICS' ||
        message?.type === 'DS_GET_PAGE_DIAGNOSTICS_LIGHT') listeners.reverse();
    for (const listener of listeners) {
      const result = await invokeRuntimeListener(listener, message, sender);
      if (result.handled) return result.value;
    }
    return null;
  }

  // Flutter/Android Options uses this to deliver browser-style messages to
  // the one live SpicyChat content runtime.
  window.__dsAndroidDispatchRuntimeMessage = dispatchRuntimeMessage;

  const runtime = {
    id: "spicychat-qol-android",
    lastError: null,

    getManifest() {
      return {
        name: "SpicyChat QOL",
        version: String(window.__spicyChatQolBundledVersion || "0.0.0")
      };
    },

    sendMessage(message, callback) {
      if(["DS_BLOCKED_BOT_ADD_RECORDS","DS_BLOCKED_BOT_REMOVE_RECORDS"].includes(message?.type)){
        const work=Promise.resolve().then(()=>window.__dsQolAndroidSyncHandleMessage?.(message)).then(r=>r||{ok:false,error:"blocked-writer-unavailable"},e=>({ok:false,error:String(e?.message||e)}));
        if(typeof callback==="function")work.then(callback);
        return work;
      }

      // DS_ANDROID_034_SCT_GUARD: block desktop-only SCT at the JS boundary.
      if (String(message?.type || "").startsWith("DS_SCT_") ||
          String(message?.type || "").startsWith("DSQ_STATS_") ||
          String(message?.type || "").startsWith("DSQ_YOUR_STATS_")) {
        const response = { ok: false, status: "unsupported-on-android" };
        if (typeof callback === "function") queueMicrotask(() => callback(response));
        return Promise.resolve(response);
      }
      // DS_ANDROID_NATIVE_BACKLOG: reviewed 0.3.22 read-only and private evidence contracts.
      if (["0.3.22","0.3.23","0.3.24","0.3.25","0.3.26","0.3.27","0.3.28","0.3.29","0.3.30","0.3.31","0.3.32","0.3.33","0.3.34","0.3.35","0.3.36","0.3.37","0.3.38"].includes(String(window.__spicyChatQolBundledVersion || "")) &&
          ["DSQ_MESSAGE_METADATA_LOOKUP", "DSQ_FAVORITES_SCAN_JOURNAL", "DS_NATIVE_MEMORY_PROBE", "DS_FAVORITES_RECOVERY_SEARCH", "DS_FETCH_PERSONA_IMAGE_DATA_URL"].includes(message?.type)) {
        const fail=()=>({ok:false,status:"native-evidence-unavailable",error:"Native evidence unavailable; existing data retained"});
        const operation=(async()=>{
          if(window.top!==window||document.hidden)return fail();
          const token=String(window.__spicyChatQolAndroidDocumentToken||""),path=location.pathname;
          const DS=window.DragonScriptQoL;
          const current=()=>token&&token===String(window.__spicyChatQolAndroidDocumentToken||"")&&path===location.pathname&&!document.hidden&&DS?.canStartForegroundWork?.()!==false;
          if(!current()||typeof DS?.readObservedAccountScope!=="function")return fail();
          const before=await DS.readObservedAccountScope();
          if(!/^[a-f0-9]{64}$/.test(before?.scope||"")||!current())return fail();
          if(message.type==="DSQ_FAVORITES_SCAN_JOURNAL" && message.scope!==(before.importedScope||before.scope))return fail();
          const isNew=["0.3.23","0.3.24","0.3.25","0.3.26","0.3.27","0.3.28","0.3.29","0.3.30","0.3.31","0.3.32","0.3.33","0.3.34","0.3.35","0.3.36","0.3.37","0.3.38"].includes(String(window.__spicyChatQolBundledVersion||""));
          const payload=isNew&&message.type==="DS_NATIVE_MEMORY_PROBE"?{...message,accountScope:before.scope}:message;
          if(["DSQ_MESSAGE_METADATA_LOOKUP","DS_NATIVE_MEMORY_PROBE"].includes(payload.type)&&payload.accountScope!==before.scope)return fail();
          const raw=await window.flutter_inappwebview.callHandler("runtimeMessage",JSON.stringify(payload),token);
          const after=await DS.readObservedAccountScope();
          if(!current()||after?.scope!==before.scope||after?.importedScope!==before.importedScope)return fail();
          return typeof raw==="string"?JSON.parse(raw):raw;
        })().catch(fail);
        if(typeof callback==="function")operation.then(callback);
        return operation;
      }
      // Older reviewed versions retain their desktop-only recovery guard.
      // Do not silently pretend a missing result means the bot was deleted.
      if (message?.type === "DS_FAVORITES_RECOVERY_SEARCH") {
        const response = {
          ok: false,
          error: "Full recovered-Favorites search requires the desktop QoL background worker. Android can still save account ID snapshots and use Later; run full recovery on desktop."
        };
        if (typeof callback === "function") queueMicrotask(() => callback(response));
        return Promise.resolve(response);
      }
      if (message?.type === "DS_OPEN_OPTIONS") {
        // DS_ANDROID_V291_OPEN_OPTIONS_PROMISE: return a result for both API
        // callers instead of silently returning undefined to Promise clients.
        const operation = window.flutter_inappwebview
          .callHandler("openOptions")
          .then(() => ({ ok: true }), () => ({ ok: false }));
        if (typeof callback === "function") operation.then(callback);
        return operation;
      }

      // DS_ANDROID_035_GUIDE: only a top-level, document-bound request.
      if (message?.type === "DS_CHARACTER_OPTIMIZATION_GUIDE_FETCH") {
        const operation = window.top !== window
          ? Promise.resolve({ok:false,error:"Top-level document required"})
          : window.flutter_inappwebview.callHandler("runtimeMessage", JSON.stringify(message),
              String(window.__spicyChatQolAndroidDocumentToken || ""))
            .then(raw => typeof raw === "string" ? JSON.parse(raw) : raw)
            .catch(() => ({ok:false,error:"Archive guide unavailable"}));
        if (typeof callback === "function") operation.then(callback);
        return operation;
      }
      if (["DS_REPORT_LINK_GET", "DS_REPORT_LINK_ADD"].includes(message?.type)) {
        const operation = window.top !== window
          ? Promise.resolve({ok:false,error:"Top-level document required"})
          : window.flutter_inappwebview.callHandler("runtimeMessage", JSON.stringify(message),
              String(window.__spicyChatQolAndroidDocumentToken || ""))
            .then(raw => typeof raw === "string" ? JSON.parse(raw) : raw)
            .catch(() => ({ok:false,error:"Native collector unavailable"}));
        if (typeof callback === "function") operation.then(callback);
        return operation;
      }
      // DS_ANDROID_0314_LOCAL_FEATURES: top-level document token and bounded reply.
      if (["DSQ_MESSAGE_METADATA_PATCH", "DSQ_NATIVE_MEMORY_FOLDERS", "DS_CONTEXT_KEEPER_MUTATE"].includes(message?.type)) {
        const operation = (async()=>{
          if(window.top!==window)return {ok:false,error:"Top-level document required"};
          const token=String(window.__spicyChatQolAndroidDocumentToken||""),path=location.pathname;
          let payload=message;
          if(message.type==="DSQ_MESSAGE_METADATA_PATCH"&&["0.3.22","0.3.23","0.3.24","0.3.25","0.3.26","0.3.27","0.3.28","0.3.29","0.3.30","0.3.31","0.3.32","0.3.33","0.3.34","0.3.35","0.3.36","0.3.37","0.3.38"].includes(String(window.__spicyChatQolBundledVersion||""))){
            // This is a request claim, not admission. Native code independently
            // verifies the current observed account. Avoid redundant JS readback
            // before the bridge call, especially at generation completion.
            const rows=Array.isArray(message.rows)?message.rows:[];
            const claims=new Set(rows.filter(r=>r?.modelResponseObserved===true&&/^[a-f0-9]{64}$/.test(r.accountScope||"")).map(r=>r.accountScope));
            if(token!==String(window.__spicyChatQolAndroidDocumentToken||"")||path!==location.pathname)return {ok:false,code:"document-changed"};
            payload={...message,androidLedgerScope:claims.size===1?[...claims][0]:null};
          }
          const raw=await window.flutter_inappwebview.callHandler("runtimeMessage",JSON.stringify(payload),token);
          return typeof raw==="string"?JSON.parse(raw):raw;
        })().catch(()=>({ok:false,error:"Native local storage unavailable"}));
        if (typeof callback === "function") operation.then(callback);
        return operation;
      }
      // DS_ANDROID_0313_OPENED: preserve callback and Promise contracts.
      if (["DSQ_OPENED_TEMP_REFRESH", "DSQ_OPENED_PROMOTE"].includes(message?.type)) {
        const operation = window.top !== window
          ? Promise.resolve({ok:false,error:"Top-level document required"})
          : window.flutter_inappwebview.callHandler("runtimeMessage", JSON.stringify(message),
              String(window.__spicyChatQolAndroidDocumentToken || ""))
            .then(raw => typeof raw === "string" ? JSON.parse(raw) : raw)
            .catch(() => ({ok:false,error:"Native Opened state unavailable"}));
        if (typeof callback === "function") operation.then(callback);
        return operation;
      }
      if (message?.type === "DSQ_PERSONA_LAST") {
        const reply = {ok:false,status:"unsupported-on-android"};
        if (typeof callback === "function") queueMicrotask(() => callback(reply));
        return Promise.resolve(reply);
      }
      // DS_ANDROID_031_RELIABILITY_V1: private native Lorebook job scope.
      if (message?.type === "DS_LOREBOOK_IMPORT_JOB" || ["DS_GENERATION_QUOTA_RESEARCH", "DS_CHAT_EXPORT_CHECKPOINT", "DS_ANDROID_CHAT_EXPORT_STREAM", "DS_ANDROID_CHAT_EXPORT_CAPTURE"].includes(message?.type)) { // DS_ANDROID_033_PRIVATE_ENGINE_V1
        if (window.top !== window) return Promise.resolve({ok:false,error:"Top-level document required"});
        return window.flutter_inappwebview.callHandler("runtimeMessage", JSON.stringify(message),
          String(window.__spicyChatQolAndroidDocumentToken || ""))
          .then(raw => typeof raw === "string" ? JSON.parse(raw) : raw)
          .catch(() => ({ok:false,error:"Native private checkpoint unavailable"}))
          .then(response => { if (typeof callback === "function") callback(response); return response; });
      }
      // DS_ANDROID_V145_287_RUNTIME_PROMISE: support Chrome's Promise-returning
      // runtime API as well as callback callers. Required for Archive presets.
      return window.flutter_inappwebview
        .callHandler("runtimeMessage", JSON.stringify(message))
        .then(raw => {
          let response = null;
          try {
            response = typeof raw === "string" ? JSON.parse(raw) : (raw || {});
          } catch {}
          if (typeof callback === "function") callback(response);
          return response;
        })
        .catch(() => {
          if (typeof callback === "function") callback(null);
          return null;
        });
    },

    onMessage: {
      addListener(listener) {
        if (
          typeof listener === "function" &&
          !_runtimeMessageListeners.includes(listener)
        ) {
          _runtimeMessageListeners.push(listener);
        }
      },
      removeListener(listener) {
        const index = _runtimeMessageListeners.indexOf(listener);
        if (index >= 0) _runtimeMessageListeners.splice(index, 1);
      },
      hasListener(listener) {
        return _runtimeMessageListeners.includes(listener);
      }
    },

    getPlatformInfo(callback) {
      const info = {
        os: "android",
        arch: "arm64",
        nacl_arch: "arm64"
      };
      if (callback) queueMicrotask(() => callback(info));
      return Promise.resolve(info);
    },

    getURL(path) {
      const relative = String(path || "");
      // DS_ANDROID_V057_BINARY_RESOURCE_FIX: only this verified PNG has a WebView data-URI mapping.
      // Never synthesize a file:// URL or serve an arbitrary package path.
      if (relative === "icons/qol-archive-cover.png") {
        return window.__dsAndroidQolArchiveCoverUrl || relative;
      }
      return relative;
    },

    openOptionsPage(callback) {
      window.flutter_inappwebview
        .callHandler("openOptions")
        .then(() => { if (callback) callback(); })
        .catch(() => { if (callback) callback(); });
    }
  };

  const alarms = {
    create() {},
    clear() {},
    onAlarm: { addListener() {}, removeListener() {} }
  };

  const tabs = {
    // The dedicated Android app intentionally has one real WebView. Keep only
    // harmless compatibility methods here; do not fake chrome.tabs.create(),
    // because QoL features can use its absence to choose an Android-safe fallback.
    query(opts, cb) {
      const result = [];
      if (cb) cb(result);
      return Promise.resolve(result);
    },
    sendMessage(tabId, msg, cb) {
      if (cb) cb(null);
      return Promise.resolve(null);
    },
    __spicyChatQolAndroidUnsupported: true
  };


  // DS_ANDROID_TRANSFER_V063_VERIFIED_DOWNLOAD: a picker response is not proof of a write.
  function requireVerifiedNativeSave(result, expectedBytes) {
    if (result?.canceled || result?.cancelled) {
      return { ok: false, canceled: true };
    }
    if (expectedBytes <= 0 || result?.ok !== true || result?.verified !== true ||
        Number(result?.bytes) !== expectedBytes) {
      throw new Error(String(result?.error || "Native download was not verified"));
    }
    return result;
  }

  async function nativeDownload(options = {}) {
    const filename = String(options.filename || "spicychat-qol-export.json");
    const url = String(options.url || "");
    if (!url) throw new Error("Missing download URL");

    const response = await fetch(url);
    const blob = await response.blob();
    const bytes = new Uint8Array(await blob.arrayBuffer());
    const result = await window.flutter_inappwebview.callHandler(
      "saveFile",
      JSON.stringify({
        filename,
        fileName: filename,
        mimeType: blob.type || "application/octet-stream",
        base64: bytesToBase64(bytes)
      })
    );
    const verified = requireVerifiedNativeSave(result, bytes.length);
    if (verified.canceled) throw new Error("Download canceled");
    return 1;
  }

  const downloads = {
    download(options, callback) {
      const promise = nativeDownload(options);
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
  };

  window.chrome = {
    storage: { local: storageLocal, onChanged: storageOnChanged },
    runtime,
    alarms,
    tabs,
    downloads
  };

  window._dsNotifyStorageChanged = function (changesJson) {
    let changes;
    try {
      changes = typeof changesJson === "string" ? JSON.parse(changesJson) : changesJson;
    } catch {
      changes = {};
    }
    emitStorageChanges(changes);
  };

  window._dsRequestExport = async function (text, filename) {
    const result = await window.flutter_inappwebview
      .callHandler("exportChat", JSON.stringify({ text, filename }));
    if (result?.ok !== true || result?.verified !== true ||
        !Number.isFinite(Number(result?.bytes)) || Number(result.bytes) <= 0) {
      throw new Error(result?.canceled ? "Export canceled" :
        result?.error || "Native export was not verified");
    }
    return result;
  };

  window._dsSaveFile = function (content, filename, mimeType) {
    return window.flutter_inappwebview.callHandler("saveFile", JSON.stringify({
      text: String(content ?? ""),
      content: String(content ?? ""),
      filename: String(filename || "spicychat-qol-export.txt"),
      fileName: String(filename || "spicychat-qol-export.txt"),
      mimeType: String(mimeType || "text/plain;charset=utf-8")
    }));
  };

  function bytesToBase64(bytes) {
    let binary = "";
    const chunkSize = 0x8000;
    for (let i = 0; i < bytes.length; i += chunkSize) {
      binary += String.fromCharCode(...bytes.subarray(i, i + chunkSize));
    }
    return btoa(binary);
  }

  // Generic Android generated-download bridge.
  //
  // Many QoL features use:
  //   Blob -> URL.createObjectURL(blob) -> detached <a download>.click()
  //
  // A document-level click listener cannot see a detached anchor, which is why
  // features such as Chat Export can appear to work but never produce a file in
  // Android WebView. Keep a temporary Blob registry and intercept BOTH attached
  // clicks and HTMLAnchorElement.click().
  const _nativeGeneratedBlobs = new Map();
  const _originalCreateObjectURL =
    typeof URL.createObjectURL === "function"
      ? URL.createObjectURL.bind(URL)
      : null;
  const _originalRevokeObjectURL =
    typeof URL.revokeObjectURL === "function"
      ? URL.revokeObjectURL.bind(URL)
      : null;
  const _originalAnchorClick = HTMLAnchorElement.prototype.click;

  function generatedDownloadFilename(link, fallback = "spicychat-qol-export.txt") {
    const requested = String(link?.download || "").trim();
    if (requested) return requested;

    try {
      const url = new URL(String(link?.href || ""), location.href);
      const leaf = decodeURIComponent(url.pathname.split("/").pop() || "").trim();
      if (leaf) return leaf;
    } catch {}

    return fallback;
  }

  function isGeneratedDownloadHref(href) {
    const value = String(href || "");
    return value.startsWith("blob:") || value.startsWith("data:");
  }

  async function saveGeneratedBlob(blob, filename) {
    if (!(blob instanceof Blob)) {
      throw new TypeError("Expected Blob");
    }

    const bytes = new Uint8Array(await blob.arrayBuffer());
    const result = await window.flutter_inappwebview.callHandler(
      "saveFile",
      JSON.stringify({
        filename,
        fileName: filename,
        mimeType: blob.type || "application/octet-stream",
        base64: bytesToBase64(bytes)
      })
    );

    return requireVerifiedNativeSave(result, bytes.length);
  }

  async function saveGeneratedHref(href, filename) {
    const value = String(href || "");
    let blob = _nativeGeneratedBlobs.get(value) || null;

    if (!blob) {
      const response = await fetch(value);
      blob = await response.blob();
    }

    return saveGeneratedBlob(blob, filename);
  }

  function routeGeneratedAnchorToNative(link, source = "anchor") {
    if (!(link instanceof HTMLAnchorElement)) return false;

    const href = String(link.href || "");
    if (!link.hasAttribute("download") || !isGeneratedDownloadHref(href)) {
      return false;
    }

    if (link.dataset.dsAndroidNativeDownloadBusy === "1") {
      return true;
    }

    link.dataset.dsAndroidNativeDownloadBusy = "1";
    const filename = generatedDownloadFilename(link);

    saveGeneratedHref(href, filename)
      .then(result => {
        if (!result?.canceled) {
          console.log(
            `[DS Bridge] Native generated download saved (${source}): ${filename}`
          );
        }
      })
      .catch(error => {
        console.warn(
          `[DS Bridge] Native generated download failed (${source})`,
          error
        );
      })
      .finally(() => {
        delete link.dataset.dsAndroidNativeDownloadBusy;
      });

    return true;
  }

  if (_originalCreateObjectURL) {
    URL.createObjectURL = function dsAndroidCreateObjectURL(object) {
      const url = _originalCreateObjectURL(object);
      if (object instanceof Blob) {
        _nativeGeneratedBlobs.set(url, object);
      }
      return url;
    };
  }

  if (_originalRevokeObjectURL) {
    URL.revokeObjectURL = function dsAndroidRevokeObjectURL(url) {
      const value = String(url || "");
      const result = _originalRevokeObjectURL(value);

      // Saving already holds its own Blob reference. Delay registry cleanup by
      // one task so create -> click -> immediate revoke patterns stay reliable.
      setTimeout(() => _nativeGeneratedBlobs.delete(value), 0);
      return result;
    };
  }

  HTMLAnchorElement.prototype.click = function dsAndroidAnchorClick() {
    if (routeGeneratedAnchorToNative(this, "programmatic-click")) {
      return;
    }
    return _originalAnchorClick.call(this);
  };

  document.addEventListener("click", event => {
    const target =
      event.target instanceof Element
        ? event.target
        : event.target?.parentElement;
    const link = target?.closest?.("a[download]");
    if (!link) return;

    if (!routeGeneratedAnchorToNative(link, "document-click")) return;

    event.preventDefault();
    event.stopPropagation();
    event.stopImmediatePropagation();
  }, true);

  // Optional stable hook for future QoL features. Existing features do not
  // need to change; this simply avoids another APK update if an extension-side
  // feature wants to explicitly use the Android-native generated-file saver.
  window._dsSaveGeneratedDownload = async function (
    source,
    filename = "spicychat-qol-export.txt",
    mimeType = "application/octet-stream"
  ) {
    if (source instanceof Blob) {
      return saveGeneratedBlob(source, String(filename));
    }

    if (source instanceof ArrayBuffer) {
      return saveGeneratedBlob(
        new Blob([source], { type: String(mimeType) }),
        String(filename)
      );
    }

    if (ArrayBuffer.isView(source)) {
      return saveGeneratedBlob(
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
    if (isGeneratedDownloadHref(value)) {
      return saveGeneratedHref(value, String(filename));
    }

    return saveGeneratedBlob(
      new Blob([value], { type: String(mimeType) }),
      String(filename)
    );
  };

  console.log("[DS Bridge] Chrome API shim installed for Flutter WebView");
})();

// === DS QOL ANDROID ACCOUNT SYNC HOTFIX BEGIN ===
"use strict";

(() => {
  if (window.__dsQolAndroidSyncServiceInstalled) return;
  window.__dsQolAndroidSyncServiceInstalled = true;
  const IS_ANDROID_OPTIONS = !!window.__spicyChatQolOptionsBridgeInstalled;
  const syncForeground = () => {
    const state = window.__dsAndroidTabLifecycle;
    return IS_ANDROID_OPTIONS || (!window.__dsAndroidOptionsSyncPaused &&
      (state ? state.foreground && state.appVisible && !state.handoff : document.visibilityState === "visible"));
  };
  let ordinaryBackgroundDeadline=0;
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
  // DS_ANDROID_V065_EARLY_ACCOUNT_OBSERVER: keep native sync aligned with shared QoL.
  // DS_ANDROID_QOL_030_SYNC_INTERVAL_V1: match shared QoL device preferences.
  const DEFAULT_SYNC_INTERVAL_MINUTES = 720;
  const VALID_SYNC_INTERVAL_MINUTES = new Set([0, 30, 60, 180, 360, 720, 1440]);
  const AUTO_SYNC_QUIET_MS = 15 * 60_000;
  const AUTO_SYNC_FALLBACK_MS = 180 * 60_000;
  const LIST_EDIT_SETTLE_MS = 90_000;
  let listPublishNotBefore = 0;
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
  let syncQueued = 0;
  window.__dsAndroidSyncBusy = () => syncQueued > 0;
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
    // Only the ordinary controller may use the native background lease. The
    // public chrome.storage API remains foreground-only.
    if(ordinaryBackgroundDeadline&&!syncForeground()) {
      return window.flutter_inappwebview.callHandler("storageSetWithChanges",JSON.stringify(value))
        .then(raw=>(typeof raw==="string"?JSON.parse(raw):raw)?.ok===true).catch(()=>false);
    }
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
    if(ordinaryBackgroundDeadline&&!syncForeground()) {
      if(Date.now()>=ordinaryBackgroundDeadline ||
        await window.flutter_inappwebview.callHandler("androidBackgroundCloudAllowed")!==true)
        throw Error("Background sync window expired; retry when active.");
      timeoutMs=Math.min(timeoutMs,Math.max(1000,ordinaryBackgroundDeadline-Date.now()));
    }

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
    if (!syncForeground()) return Promise.resolve({ok:false,error:'foreground-tab-required'});
    syncQueued++;
    const guarded = () => syncForeground() ? task() : {ok:false,error:'foreground-tab-required'};
    const run = syncChain.then(guarded, guarded).finally(() => { syncQueued--; });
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
  // The options path must relay to the trusted main document, never infer
  // the account from stale cached configuration.
  async function sendAndroidMainTabMessage(message) {
    const raw=await window.flutter_inappwebview.callHandler("optionsMainTabMessage",JSON.stringify(message));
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
      await (explicit?requireScannerScope(c.scope,true):requireScannerScope(c.scope,false).catch(()=>requireScannerScope(c.scope,true)));const base=await scannerVault("get",scannerVaultId(c));if(!base)throw Error("Unlock scanner sync with your passphrase on this device.");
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


  // Android foreground scanner. Reuse the audited QoL inventory/favorites/
  // collections readers, without the browser background worker or alarm APIs.
  const SCANNER_LAST_SCAN="dsqAndroidScannerLastScanV1";
  let scannerSliceRunning=false;
  const scannerMetrics={requests:0,success:0,failed:0,requestMs:0,maxRequestMs:0,checkpointPages:0,checkpointRecords:0,checkpointMs:0,restoredPages:0,cacheHits:0,slices:0,sliceMs:0};
  if(!IS_ANDROID_OPTIONS)window.__dsAndroidScannerMetrics=()=>({...scannerMetrics});
  let androidScannerModuleLoad=null;
  async function ensureAndroidScannerRuntime(){
    if(globalThis.DSQYourStatsScan&&globalThis.DSQYourStatsStorage)return true;
    if(!androidScannerModuleLoad)androidScannerModuleLoad=(async()=>{
      const r=await window.flutter_inappwebview.callHandler("dsLoadOptionalQolModule","shared/android-scanner-runtime-v1",String(window.__spicyChatQolAndroidDocumentToken||""));
      return r?.ok===true&&!!globalThis.DSQYourStatsScan&&!!globalThis.DSQYourStatsStorage;
    })().finally(()=>{androidScannerModuleLoad=null;});
    return androidScannerModuleLoad;
  }
  async function runAndroidScannerSlice(){
    // Native WebViews share origin locks; even during a foreground handoff
    // only one scanner can own the account checkpoint journal.
    if(!syncForeground()||!globalThis.navigator?.locks?.request)return;
    return navigator.locks.request("dsq-android-shared-scanner-v1",{ifAvailable:true},lock=>lock?runAndroidScannerSliceOwned():undefined);
  }
  async function runAndroidScannerSliceOwned(){
    if(IS_ANDROID_OPTIONS||scannerSliceRunning||!syncForeground()||!["0.3.32","0.3.33","0.3.34","0.3.35","0.3.36","0.3.37","0.3.38"].includes(String(window.__spicyChatQolBundledVersion)))return;
    const DS=window.DragonScriptQoL;
    if(!DS?.readAndroidScanner||DS.state?.settings?.enabled===false||DS.state?.chatExportLock?.active||DS.chatAutomationWorkObserved?.()||DS.nativeGenerationActivityObserved?.()||document.activeElement?.matches?.("textarea,input,[contenteditable=true]"))return;
    const readKeys=[SCANNER_SYNC_CONFIG,SCANNER_SCAN_CONFIG,SCANNER_JOB,SCANNER_LAST_SCAN,"dsqSharedScannerCommandV2"];
    const initial=await storageGet(readKeys),preset=initial[SCANNER_SYNC_CONFIG],scan=initial[SCANNER_SCAN_CONFIG];
    if(!preset||!["producer","both","local"].includes(preset.role)||!scannerScope(preset.scope)||scan?.key!==preset.scope||scan.mode==="disabled")return;
    const get=async k=>(await strictStorageGet([k]))[k],put=async(k,v)=>{if(!await storageSet({[k]:v}))throw Error("Scanner checkpoint was not saved.");};
    const scoped=(name,key)=>name+":"+key, uuid=scannerUuid;
    const pause=message=>Object.assign(Error(message),{scanPause:true});
    const scope=preset.scope;
    let j=initial[SCANNER_JOB],stamp=initial[SCANNER_LAST_SCAN]||{},command=initial.dsqSharedScannerCommandV2;
    let selected=["local","favorites","collections","inventory","metadata","history"].filter(k=>k==="history"?scan.history===true:scan[k]!==false);
    if(!selected.length)return;
    scannerSliceRunning=true;const sliceStart=Date.now();scannerMetrics.slices++;
    try{
      if(j?.key!==scope)j=null;
      const account=await verifiedScannerAccount(false).catch(()=>verifiedScannerAccount(true)).catch(()=>null);if(account?.key!==scope)return;
      if(command?.key===scope&&typeof command.id==="string"&&stamp.command!==command.id){
        if(j&&["pause","cancel"].includes(command.type)){j.phase=command.type==="pause"?"paused":"cancelled";await put(SCANNER_JOB,j);}
        if(j&&command.type==="resume"&&["paused","cancelled","waiting"].includes(j.phase)){j.phase="queued";j.retryAt=0;await put(SCANNER_JOB,j);}
        if(command.type==="run"&&j&&["running","queued","waiting","paused"].includes(j.phase)){
          for(const t of selected.filter(t=>Array.isArray(command.tasks)&&command.tasks.includes(t)))if(!j.tasks[t]||j.tasks[t].state==="partial"||j.tasks[t].state==="error")j.tasks[t]={state:"pending",done:0,total:null};
          if(j.plan==="quick"&&command.plan==="staged"){j.plan="staged";if(j.tasks.metadata&&selected.includes("metadata"))j.tasks.metadata.state="pending";}
          j.manual=true;j.phase="queued";j.retryAt=0;await put(SCANNER_JOB,j);
        }else if(command.type==="run"&&(!j||["finished","failed","cancelled"].includes(j.phase))){
          j=null;
          const tasks=Array.isArray(command.tasks)?command.tasks:selected;
          const supported=selected.filter(t=>tasks.includes(t));
          if(!supported.length){await put("dsqIdleReadStatusV1",{version:2,key:scope,state:"waiting",message:"Selected tasks are not available on Android.",at:Date.now()});await put(SCANNER_LAST_SCAN,{...stamp,command:command.id,force:false});return;}
          j={version:2,id:crypto.randomUUID(),key:scope,manual:true,plan:["quick","staged"].includes(command.plan)?command.plan:"selected",phase:"queued",createdAt:Date.now(),requests:0,tasks:Object.fromEntries(supported.map(t=>[t,{state:"pending",done:0,total:null}]))};
          await put(SCANNER_JOB,j);
        }
        stamp={...stamp,command:command.id,force:!j&&(command.type==="run"||command.type==="resume")};await put(SCANNER_LAST_SCAN,stamp);
      }
      if(j&&["paused","cancelled"].includes(j.phase))return;
      if(j?.phase==="finished"&&scan.history===true&&scan.mode!=="manual"&&!stamp.force&&Date.now()-(j.fullCompletedAt||j.completedAt||0)<6*3600000){
        const dirty=(await get(scoped('dsqHistoryInvalidationsV1',scope)))?.rows||{};
        const last=j.mutationThrough||j.createdAt||0, lastId=j.mutationLastId||"";
        const eligible=Object.entries(dirty).filter(([id,r])=>uuid(id)&&uuid(r?.bot)&&Number.isSafeInteger(r.at)&&(r.at>last||r.at===last&&id>lastId)).sort((a,b)=>a[1].at-b[1].at||a[0].localeCompare(b[0])).slice(0,30);
        if(eligible.length&&Date.now()-(j.completedAt||0)>60000){
          const end=eligible.at(-1);j={version:2,id:crypto.randomUUID(),key:scope,manual:false,plan:"targeted",phase:"queued",createdAt:Date.now(),requests:0,mutationThrough:end[1].at,mutationLastId:end[0],fullCompletedAt:j.fullCompletedAt||j.completedAt,targetedRows:eligible.map(([id,r])=>({id,character_id:r.bot})),tasks:{history:{state:"pending",done:0,total:eligible.length}}};
          await put(SCANNER_JOB,j);
        }
      }
      if(!j||["finished","failed"].includes(j.phase)){
        if(!stamp.force&&(scan.mode==="manual"||j?.completedAt&&Date.now()-(j.fullCompletedAt||j.completedAt)<6*3600000))return;
        j={version:2,id:crypto.randomUUID(),key:scope,manual:stamp.force===true,phase:"queued",createdAt:Date.now(),requests:0,tasks:Object.fromEntries(selected.map(t=>[t,{state:"pending",done:0,total:null}]))};
        await put(SCANNER_JOB,j);stamp={...stamp,force:false};await put(SCANNER_LAST_SCAN,stamp);
      }
      if(j.retryAt>Date.now())return;
      for(const [t,v] of Object.entries(j.tasks||{}))if(!selected.includes(t)&&!["complete","partial","error"].includes(v.state)){v.state="partial";v.note="Device permission disabled; checkpoint retained.";}
      selected=selected.filter(t=>Object.hasOwn(j.tasks,t));
      const start=Date.now();let requests=0;
      const accountId=await DS.readPersonaHistoryAccount({cachedOnly:true});
      if(!accountId)throw pause("Verify the native account before scanning.");
      const owned=async()=>{
        const current=await storageGet([SCANNER_SYNC_CONFIG,SCANNER_SCAN_CONFIG,SCANNER_JOB,"dsqSharedScannerCommandV2"]);
        const p=current[SCANNER_SYNC_CONFIG],job=current[SCANNER_JOB];
        if(!syncForeground()||DS.state?.settings?.enabled===false||p?.role!==preset.role||p.scope!==scope||current[SCANNER_SCAN_CONFIG]?.key!==scope||current[SCANNER_SCAN_CONFIG]?.mode==="disabled"||job?.id!==j.id||["paused","cancelled"].includes(job.phase)||DS.state?.chatExportLock?.active||DS.nativeGenerationActivityObserved?.()||DS.chatAutomationWorkObserved?.()||document.activeElement?.matches?.("textarea,input,[contenteditable=true]"))throw pause("Scanner paused while chat or device settings change.");
        const pending=current.dsqSharedScannerCommandV2;
        if(pending?.key===scope&&pending.id!==stamp.command)throw pause("Scanner command changed; checkpoint retained.");
        if((await verifiedScannerAccount(false)).key!==scope)throw pause("Native account changed; scanner paused.");
        return current[SCANNER_SCAN_CONFIG];
      };
      const guard=async()=>{await owned();if(requests>=4||Date.now()-start>35000)throw pause("Foreground slice checkpointed; continuing at the next scheduled check.");};
      async function persist(job){await owned();const current=await get(SCANNER_JOB);if(current?.id!==job.id||["paused","cancelled"].includes(current.phase))throw pause("Scanner changed; checkpoint retained.");await put(SCANNER_JOB,job);}
      const setTask=(job,t,patch)=>Object.assign(job.tasks[t],patch);
      const report=(phase,message)=>put("dsqIdleReadStatusV1",{version:2,key:scope,jobId:j.id,state:phase,message,at:Date.now(),tasks:j.tasks,requests:j.requests});
      const progress=async(job,t,patch)=>{setTask(job,t,patch);await persist(job);await report("running","Scanning "+t+"…");};
      const read=async(action,extra={},taskOverride=null)=>{
        const task=taskOverride||(action==="history"?"history":action==="botMetadata"?"metadata":action==="favoritePage"?"favorites":["collections","collectionMembers"].includes(action)?"collections":"inventory");
        const allowed=async()=>{const c=await owned();if(task==="history"?c.history!==true:c[task]===false)throw pause("Device task permission changed.");};
        await guard();if(requests)await new Promise(r=>setTimeout(r,1200));await guard();await allowed();requests++;j.requests++;scannerMetrics.requests++;
        const at=Date.now();try{const r=await DS.readAndroidScanner(action,{...extra,accountId,scope});await allowed();if(!r?.ok){const message=r?.error||"Native scanner read unavailable.";if(action==="botMetadata"&&/HTTP (404|410)\b|^Character identity unavailable$/.test(message))throw Object.assign(Error(message),{metadataUnavailable:true});throw pause(message);}scannerMetrics.success++;return r;}
        catch(e){scannerMetrics.failed++;throw e;}finally{const ms=Date.now()-at;scannerMetrics.requestMs+=ms;scannerMetrics.maxRequestMs=Math.max(scannerMetrics.maxRequestMs,ms);}
      };
      function idsOf(ids,limit=150000){if(!Array.isArray(ids)||ids.length>limit||ids.some(x=>!uuid(x)))throw Error('Unverified ID list');const out=ids.map(x=>x.toLowerCase());if(new Set(out).size!==out.length)throw Error('Duplicate native IDs');return out;}
      async function inventory(j,read,guard){
       const k=scoped('dsqScannerInventoryV2',j.key),old=await get(k);let s=old?.jobId===j.id?old:{version:2,jobId:j.id,outer:'',seeds:null,i:0,inner:'',outerSeen:[],innerSeen:[],bots:{},conversations:{},visited:0,finished:false};
       // Persist only compact identities, timestamps and counters. No message text.
       const normalize=(r,b)=>{const id=String(r?.id||'').toLowerCase(),bot=String(r?.character_id||b||'').toLowerCase();if(!uuid(id)||!uuid(bot)||(b&&b!==bot))throw Error('Invalid conversation identity');return Object.fromEntries(Object.entries({...r,id,character_id:bot}).filter(([k])=>["id","character_id","botName","botTitle","botAvatar","user_persona_id","num_messages","message_count","userMessageCount","hasConfirmedUserMessage","updatedAt"].includes(k)));};
       const setting=await chrome.storage.local.get(['settings','dsSettingV1:enablePersonaChatHistory']);
       const collectPersona=(setting['dsSettingV1:enablePersonaChatHistory']??setting.settings?.enablePersonaChatHistory)===true;
       // Keep previously confirmed associations even if a new run is interrupted.
       if(collectPersona&&!s.personaRows)s.personaRows=old?.personaRows&&typeof old.personaRows==='object'?old.personaRows:{};
       if(!collectPersona&&old?.personaRows&&!s.personaRows)s.personaRows=old.personaRows;
       let personaRowCount=Object.keys(s.personaRows||{}).length;
       const save=async()=>{await owned();s.checkedAt=Date.now();await put(k,s);await publishInventoryUsage(scope);await progress(j,'inventory',{done:s.visited,bots:Object.keys(s.bots).length,note:s.finished?'Native inventory complete':'Conversation identities discovered; message contents not read'});};
       const pageBudget=j.manual?12:5;let slicePages=0;while(!s.finished&&slicePages<pageBudget){await guard();
        if(!s.seeds){slicePages++;const r=await read('list',{cursor:s.outer});if(!Array.isArray(r.rows)||r.rows.length>100)throw Error('Invalid conversation inventory page');s.seeds=r.rows.map(r=>normalize(r));s.i=0;if(!s.seeds.length){s.finished=true;break;}await save();}
        if(s.i>=s.seeds.length){if(s.seeds.length<100){s.finished=true;break;}const next=s.seeds.at(-1).character_id;if(next===s.outer||s.outerSeen.includes(next))throw Error('Conversation inventory cursor repeated');s.outerSeen.push(next);s.outer=next;s.seeds=null;await save();continue;}
        const seed=s.seeds[s.i],bot=seed.character_id;
        if(s.bots[bot]?.complete){s.i++;s.inner='';s.innerSeen=[];await save();continue;}
        let entry=s.bots[bot]||{id:bot,conversationCount:0,userMessageCount:0,userCountKnown:0,confirmedUse:0,name:seed.botName||'',title:seed.botTitle||'',avatar:seed.botAvatar||'',complete:false};
        if(slicePages>=pageBudget)break;slicePages++;const r=await read('list',{botId:bot,cursor:s.inner});if(!Array.isArray(r.rows)||r.rows.length>100)throw Error('Invalid per-chatbot conversation list');
        for(const raw of r.rows){const row=normalize(raw,bot);if(s.conversations[row.id]&&s.conversations[row.id]!==bot)throw Error('Conversation identity conflict');if(collectPersona){
            const at=Date.now(),oldRow=s.personaRows[row.id],pid=uuid(row.user_persona_id)?row.user_persona_id.toLowerCase():null;
            if((!oldRow||oldRow.bot===bot)&&(oldRow||personaRowCount<50000)){
              const obs=new Map((oldRow?.observedPersonas||[]).filter(v=>uuid(v?.id)&&Number.isSafeInteger(v.at)).map(v=>[v.id,v.at]));
              if(pid)obs.set(pid,at);
              const observedPersonas=[...obs].map(([id,at])=>({id,at})).sort((a,b)=>b.at-a.at||a.id.localeCompare(b.id)).slice(0,32);
              const count=row.num_messages??row.message_count;const n=count!==null&&count!==undefined&&count!==''&&Number.isSafeInteger(Number(count))&&Number(count)>=0?Number(count):null;
              if(!oldRow)personaRowCount++;
              s.personaRows[row.id]={bot,conversation:row.id,at,persona:pid,observedPersonas,latestConfirmed:observedPersonas[0]&&observedPersonas[0].at!==observedPersonas[1]?.at?observedPersonas[0]:null,source:'native-list',name:row.botName||oldRow?.name||'',title:row.botTitle||oldRow?.title||'',lastAt:row.updatedAt||oldRow?.lastAt||null,messageCount:n??oldRow?.messageCount??null};
            }
          }
          if(s.conversations[row.id])continue;
          if(s.visited>=50000)throw Error('Inventory safety cap reached (50,000 conversation IDs)');s.conversations[row.id]=bot;s.visited++;entry.conversationCount++;
          if(Number.isSafeInteger(row.userMessageCount)&&row.userMessageCount>=0){entry.userCountKnown++;entry.userMessageCount=Math.max(entry.userMessageCount,row.userMessageCount);if(row.userMessageCount>0)entry.confirmedUse++;}
          else if(row.hasConfirmedUserMessage===true){entry.confirmedUse++;entry.userMessageCount=Math.max(entry.userMessageCount,1);}
          if(uuid(row.user_persona_id)){
            const id=row.user_persona_id.toLowerCase(),n=Number.isSafeInteger(row.userMessageCount)&&row.userMessageCount>0?row.userMessageCount:row.hasConfirmedUserMessage===true?1:0;
            if(n>0){entry.personaUse||={};if(Object.hasOwn(entry.personaUse,id)||Object.keys(entry.personaUse).length<100)entry.personaUse[id]=Math.max(entry.personaUse[id]||0,n);}
          }
          entry.name||=row.botName||'';entry.title||=row.botTitle||'';entry.avatar||=row.botAvatar||'';if(row.updatedAt&&String(row.updatedAt)>String(entry.lastActivity||''))entry.lastActivity=String(row.updatedAt).slice(0,80);
        }
        s.bots[bot]=entry;
        if(r.rows.length<100){if(s.conversations[seed.id]!==bot)throw Error('Known conversation missing from native per-chatbot list');entry.complete=true;s.i++;s.inner='';s.innerSeen=[];}
        else {const next=normalize(r.rows.at(-1),bot).id;if(next===s.inner||s.innerSeen.includes(next))throw Error('Conversation cursor repeated');s.innerSeen.push(next);s.inner=next;}
        await save();
       }
       await save();setTask(j,'inventory',{state:s.finished?'complete':'pending',done:s.visited,total:s.finished?s.visited:null,bots:Object.keys(s.bots).length,note:s.finished?'Verified conversation inventory; user counts only where native evidence exists.':'Inventory checkpoint saved; more pages pending.'});return s;
      }
      async function favorites(j,read,guard){
       const k=scoped('dsqScannerFavoritesWorkV2',j.key);let s=await get(k);if(s?.jobId!==j.id)s={jobId:j.id,ids:[],cursor:'',seen:[]};
       for(let pages=0;pages<3;pages++){await guard();const r=await read('favoritePage',{cursor:s.cursor});const page=idsOf(r.ids,2000),seen=new Set(s.ids);if(page.some(id=>seen.has(id)))throw Error('Favorites pagination repeated');s.ids.push(...page);if(s.ids.length>150000)throw Error('Favorites safety cap reached');
         if(r.terminal===true){const target=scoped('dsqIdleFavoritesV1',j.key),prior=await get(target),ids=s.ids.sort();await put(target,{version:1,ids,checkedAt:Date.now(),previous:prior?.ids?.join(',')===ids.join(',')?prior.previous||[]:prior?.ids?[{ids:prior.ids,checkedAt:prior.checkedAt},...(prior.previous||[])].slice(0,2):[]});setTask(j,'favorites',{state:'complete',done:ids.length,total:ids.length});return;}
         if(!r.cursorAvailable||typeof r.cursor!=='string'||!r.cursor||s.seen.includes(r.cursor)){await put(k,s);setTask(j,'favorites',{state:'partial',done:s.ids.length,note:'Native continuation encoding unavailable; previous verified snapshot preserved.'});return;}
         s.seen.push(r.cursor);s.cursor=r.cursor;await put(k,s);await progress(j,'favorites',{done:s.ids.length});
       }
       setTask(j,'favorites',{state:'pending',done:s.ids.length,note:'Favorites pagination checkpointed.'});
      }
      async function collections(j,read,guard){
       const k=scoped('dsqScannerCollectionsV2',j.key),work=scoped('dsqScannerCollectionsWorkV2',j.key);let s=await get(work);
       if(s?.jobId!==j.id){const r=await read('collections');if(!Array.isArray(r.rows)||r.rows.some(x=>!uuid(x.id)||!Number.isSafeInteger(x.itemCount)||x.itemCount<0))throw Error('Invalid collection list');s={version:2,jobId:j.id,rows:r.rows,index:0};await put(work,s);}
       let pages=0;while(s.index<s.rows.length&&pages++<4){await guard();const c=s.rows[s.index];try{const r=await read('collectionMembers',{collectionId:c.id});const ids=idsOf(r.ids);if(ids.length===c.itemCount){c.ids=ids;c.verified=true;}else c.verified=false;}catch(e){if(e.scanPause||/HTTP (401|403|429|5\d\d)/i.test(e.message))throw e;c.verified=false;c.note='Membership unavailable';}
        s.index++;await put(work,s);await progress(j,'collections',{done:s.index,total:s.rows.length,verified:s.rows.filter(c=>c.verified).length});
       }
       if(s.index<s.rows.length){setTask(j,'collections',{state:'pending',done:s.index,total:s.rows.length,note:'Collection membership checkpointed.'});return;}
       const complete=s.rows.every(c=>c.verified),prior=await get(k);if(complete||!prior?.complete)await put(k,{version:2,checkedAt:Date.now(),complete,rows:s.rows});setTask(j,'collections',{state:complete?'complete':'partial',done:s.rows.filter(c=>c.verified).length,total:s.rows.length,note:complete?'Verified memberships':'Some memberships could not be verified; prior complete snapshot retained.'});
      }
      async function local(j,guard){
       await guard();const reviewKey=scoped('dsqPrivateReviewsV1',j.key),data=await chrome.storage.local.get([reviewKey,'blockedBots','openedChatMeta','laterBots','favoriteBots']);
       const reviews=Object.values(data[reviewKey]?.records||{}).filter(r=>r?.kind==='chatbot'&&uuid(r.id)),blocks=data.blockedBots,ids=Array.isArray(blocks)?blocks:Array.isArray(blocks?.ids)?blocks.ids:[];
       const explicit=ids.filter(id=>blocks?.meta?.[id]?.manualBlocked===true).length;
       const localCounts={reviews:reviews.length,blockedBrowserWide:ids.length,explicitManualBlocks:explicit,laterBrowserWide:Array.isArray(data.laterBots?.ids)?data.laterBots.ids.length:0,openedBrowserWide:Object.keys(data.openedChatMeta||{}).length};
       await put(scoped('dsqScannerLocalEvidenceV2',j.key),{version:2,checkedAt:Date.now(),...localCounts});setTask(j,'local',{state:'complete',done:reviews.length,note:reviews.length+' private chatbot reviews; '+ids.length+' browser-wide blocked IDs ('+explicit+' explicitly manual). No unrelated negative learning.'});
      }
      async function metadata(j,read,guard){
        const k=scoped("dsqScannerMetadataV2",scope),old=await get(k);
        let m=old?.version===2?old:{version:2,rows:{},unavailable:{}};
        if(m.jobId!==j.id){const inv=await get(scoped("dsqScannerInventoryV2",scope)),fav=await get(scoped("dsqIdleFavoritesV1",scope)),coll=await get(scoped("dsqScannerCollectionsV2",scope)),reviews=await get(scoped("dsqPrivateReviewsV1",scope));
          m={...m,jobId:j.id,index:0,ids:[...new Set([...Object.values(reviews?.records||{}).filter(r=>r.kind==="chatbot").map(r=>r.id),...(fav?.ids||[]),...Object.keys(inv?.bots||{}),...(coll?.rows||[]).flatMap(c=>c.verified?c.ids:[])].filter(uuid).map(id=>id.toLowerCase()))].slice(0,50000)};
        }
        const total=j.plan==="quick"?Math.min(20,m.ids.length):m.ids.length;
        while(m.index<total){await guard();const id=m.ids[m.index],prior=m.rows[id];
          if((prior?.nativeVerifiedAt&&Date.now()-prior.nativeVerifiedAt<7*86400000)||Date.now()-(m.unavailable?.[id]||0)<86400000){scannerMetrics.cacheHits++;m.index++;if(m.index<total&&m.index%32!==0)continue;}
          else{
            try{const r=await read("botMetadata",{botId:id});m.rows[id]={...prior,id,name:scannerText(r.name,200),title:scannerText(r.title,200),nativeVerifiedAt:Date.now()};}
            catch(e){if(!e.metadataUnavailable)throw e;(m.unavailable||={})[id]=Date.now();}
            m.index++;
          }
          m.checkedAt=Date.now();await owned();await put(k,m);await publishInventoryUsage(scope);await progress(j,"metadata",{done:m.index,total});
        }
        setTask(j,"metadata",{state:"complete",done:m.index,total,note:"Verified native names and titles; unavailable metadata not inferred."});
      }
      async function history(j,read,guard){
        if((await owned()).history!==true)throw pause("Deep history permission disabled.");
        if(!await ensureAndroidScannerRuntime())throw Error("Reviewed shared history runtime unavailable for this QoL version.");
        const k=scoped("dsqIdleScanV1",scope),previous=await get(k);
        let state=previous?.jobId===j.id?previous:DSQYourStatsScan.initial();
        if(state!==previous&&j.targetedRows?.length){state.targeted=true;state.seeds=j.targetedRows;}
        state.jobId=j.id;
        if(state.finished){setTask(j,"history",{state:state.partial?"partial":"complete",done:state.visited,total:state.visited});return;}
        const lane="shared";
        const usage=new Map(),cloneIdentities=new Set();
        const ancestry=await get(scoped("dsqCloneAncestryV1",scope));
        if(ancestry?.version===1)for(const r of Object.values(ancestry.rows||{}))if(r.sourceEvidence==="explicit-native-clone-receipt"&&uuid(r.source)&&uuid(r.destination)&&cloneIdentities.size<1000){cloneIdentities.add(r.source);cloneIdentities.add(r.destination);}
        const invalidations=(await get(scoped("dsqHistoryInvalidationsV1",scope)))?.rows||{};
        const store=await DSQYourStatsStorage.open({enabled:true,accountKey:scope});
        // Native consent/ownership checked immediately before each durable write.
        const checkedStore={...store,putBatch:async input=>{if((await owned()).history!==true)throw pause("Deep history permission disabled.");return store.putBatch(input);},
          checkpointAppend:async(...args)=>{if((await owned()).history!==true)throw pause("Deep history permission disabled.");return store.checkpointAppend(...args);},
          checkpointClear:async(...args)=>{if((await owned()).history!==true)throw pause("Deep history permission disabled.");return store.checkpointClear(...args);}};
        try{
          await DSQYourStatsScan.scan({state,read:(action,extra)=>read(action,extra,"history"),store:checkedStore,storage:DSQYourStatsStorage,checkpointLane:lane,resume:{},maxBots:6,invalidations,cloneIdentities,
            check:()=>{if(!syncForeground())throw pause("Scanner backgrounded; committed pages retained.");},
            pageProgress:info=>{if(info.restored)scannerMetrics.restoredPages+=info.pages;else{scannerMetrics.checkpointPages++;scannerMetrics.checkpointMs+=info.checkpointMs||0;}scannerMetrics.checkpointRecords=Math.max(scannerMetrics.checkpointRecords,info.records||0);},
            completeProgress:snap=>{if(snap.complete&&snap.attribution==="verified-native"){const old=usage.get(snap.botId)||{user:0,personaUse:{}};usage.set(snap.botId,{user:Math.max(old.user,snap.totals.user||0),personaUse:mergePersonaUse(old.personaUse,snap.nativeFeatures?.personas)});}},
            checkpoint:async value=>{
              if((await owned()).history!==true)throw pause("Deep history permission disabled.");
              // Publish only aggregate verified usage, never message content.
              if(usage.size){const uk=scoped("dsqForYouUsageV1",scope),old=await get(uk),map=new Map((old?.bots||[]).map(r=>[r.id,r]));for(const [id,v] of usage){const r=map.get(id)||{id};map.set(id,{...r,userMessageCount:Math.max(r.userMessageCount||0,v.user),personaUse:mergePersonaUse(r.personaUse,v.personaUse),usageEvidence:"verified native history lower bound"});}await put(uk,{...old,version:1,checkedAt:Date.now(),bots:[...map.values()]});usage.clear();}
              await put(k,value);await progress(j,"history",{done:value.visited,bots:value.bots,stored:value.stored,skipped:value.skipped,note:"Verified histories; durable compact checkpoints."});
            }});
        }finally{store.close();}
        if(state.finished)setTask(j,"history",{state:state.partial?"partial":"complete",done:state.visited,total:state.visited});
        else throw pause("History slice checkpointed.");
      }
      function mergePersonaUse(a,b){const out={};for(const source of [a,b])for(const [id,n] of Object.entries(source||{}))if(uuid(id)&&Number.isSafeInteger(n)&&n>0&&(Object.hasOwn(out,id)||Object.keys(out).length<100))out[id]=Math.max(out[id]||0,n);return out;}
      async function publishInventoryUsage(key){
       const inv=await get(scoped('dsqScannerInventoryV2',key));if(!inv)return;
       const meta=await get(scoped('dsqScannerMetadataV2',key)),usageKey=scoped('dsqForYouUsageV1',key),prior=await get(usageKey);if(prior?.inventoryCheckedAt===inv.checkedAt&&prior?.metadataCheckedAt===(meta?.checkedAt||0))return;const map=new Map((prior?.bots||[]).filter(r=>uuid(r.id)).map(r=>[r.id,r]));
       for(const r of Object.values(inv.bots||{})){const old=map.get(r.id)||{},m=meta?.rows?.[r.id]||{};map.set(r.id,{...old,id:r.id,name:m.name||r.name||old.name,title:m.title||r.title||old.title,creator:m.creator||old.creator,tags:m.tags||old.tags,userMessageCount:Math.max(old.userMessageCount||0,r.userMessageCount||0),conversationCount:inv.finished?r.conversationCount:Math.max(old.conversationCount||0,r.conversationCount||0),confirmedUse:inv.finished?r.confirmedUse:Math.max(old.confirmedUse||0,r.confirmedUse||0),personaUse:mergePersonaUse(old.personaUse,r.personaUse),usageEvidence:'native inventory lower bound'});}
       await put(usageKey,{version:1,checkedAt:Date.now(),complete:inv.finished===true,inventoryCheckedAt:inv.checkedAt,metadataCheckedAt:meta?.checkedAt||0,rows:inv.visited||0,bots:[...map.values()]});
      }

      j.phase="running";await persist(j);
      for(const t of selected){
        if(!j.tasks[t]||["complete","partial","error"].includes(j.tasks[t].state))continue;
        await guard();await progress(j,t,{state:"running"});
        try{
          if(t==="local")await local(j,guard);
          else if(t==="favorites")await favorites(j,read,guard);
          else if(t==="collections")await collections(j,read,guard);
          else if(t==="inventory")await inventory(j,read,guard);
          else if(t==="metadata")await metadata(j,read,guard);
          else if(t==="history")await history(j,read,guard);
          await persist(j);
        }catch(e){if(e.scanPause)throw e;setTask(j,t,{state:"error",note:safeErrorMessage(e)});await persist(j);}
      }
      if(j.tasks.inventory||j.tasks.metadata){await owned();await publishInventoryUsage(scope);}
      j.phase=Object.values(j.tasks).every(t=>["complete","partial","error"].includes(t.state))?"finished":"waiting";
      if(j.phase==="finished"){j.completedAt=Date.now();if(j.plan!=="targeted")j.fullCompletedAt=j.completedAt;}
      await persist(j);await report(j.phase,j.phase==="finished"?"Android scanner finished; check individual task results.":"Scanner checkpoint saved.");
    }catch(e){
      // Only mutate this job, never a replacement or explicitly paused job.
      if(j&&syncForeground()){
        const latest=await storageGet([SCANNER_SYNC_CONFIG,SCANNER_JOB]);
        if(latest[SCANNER_SYNC_CONFIG]?.role===preset.role&&latest[SCANNER_SYNC_CONFIG]?.scope===scope&&latest[SCANNER_JOB]?.id===j.id&&!["paused","cancelled"].includes(latest[SCANNER_JOB].phase)){
          j.phase="waiting";j.retryAt=Date.now()+60000;await put(SCANNER_JOB,j);
          await put("dsqIdleReadStatusV1",{version:2,key:scope,jobId:j.id,state:"waiting",message:safeErrorMessage(e),tasks:j.tasks,at:Date.now(),requests:j.requests});
        }
      }
    }finally{scannerSliceRunning=false;scannerMetrics.sliceMs+=Date.now()-sliceStart;}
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
    if (!syncForeground()) return {ok:false,error:'foreground-tab-required'};
    if (/^DS_QOL_SYNC_(?:SCANNER_|PRIVATE_)/.test(type)&&!["0.3.32","0.3.33","0.3.34","0.3.35","0.3.36","0.3.37","0.3.38"].includes(String(window.__spicyChatQolBundledVersion)))return {ok:false,error:"unsupported_version"};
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
    // No native background worker: do not poll sync while a chat is hidden or
    // issue network reads on every quick app switch. Manual sync is unchanged.
    // One due-time timer, no service-worker emulation or background polling.
    // The Options WebView only persists preferences; the main WebView owns sync.
    // A single native-admitted ordinary sync window on Activity departure.
    // Do not relax syncForeground(): scanners and private transfers still require it.
    const runDueOrdinary=async(admitted,recovering=false)=>{
      if(!await admitted())return "deferred";
      const {state,auth,prefs}=await getSyncContext();
      if(!state.accountId||!auth.token)return "deferred";
      if(state.paused||!state.automatic||!await cloudProviderSelected())return "skipped";
      if(Number((await getCloudBackoff()).until||0)>Date.now())return "deferred";
      const interval=prefs.syncIntervalMinutes*60000;
      const due=interval>0&&(!["off","manual"].includes(prefs.mode)||anyListsActive(prefs))&&Date.now()-Math.max(state.lastSyncAt||0,recovering?0:state.lastSyncAttemptAt||0)>=interval;
      if(!due)return "skipped";
      if(!await admitted())return "deferred";
      try{const result=await syncNowInternal();return result?.partial?"partial":result?.receipt?"completed":result?.ok?"skipped":"deferred";}
      catch{return "deferred";}
    };
    window.__dsAndroidResumePendingCloudSync=()=>{
      if(!syncForeground()||syncQueued||ordinaryBackgroundDeadline||window.__dsAndroidOptionsSyncPaused)return Promise.resolve("deferred");
      syncQueued++;
      const task=()=>runDueOrdinary(async()=>syncForeground()&&!window.__dsAndroidOptionsSyncPaused,true);
      const run=syncChain.then(task,task).finally(()=>{syncQueued--;});
      syncChain=run.catch(()=>{});
      return run;
    };
    window.__dsAndroidRunDueBackgroundCloudSync=()=>{
      if(syncForeground())return Promise.resolve("skipped");
      if(syncQueued||ordinaryBackgroundDeadline||window.__dsAndroidOptionsSyncPaused)return Promise.resolve("deferred");
      const deadline=Date.now()+22000;
      ordinaryBackgroundDeadline=deadline;
      const task=()=>runDueOrdinary(async()=>!syncForeground()&&Date.now()<deadline&&
        await window.flutter_inappwebview.callHandler("androidBackgroundCloudAllowed")===true);
      syncQueued++;
      const run=syncChain.then(task,task).finally(()=>{ordinaryBackgroundDeadline=0;syncQueued--;});
      syncChain=run.catch(()=>{});
      return run;
    };
    let autoTimer = null;
    let autoInFlight = false;
    let autoRecheckPending = false;
    let lastAutoAttempt = 0;
    let lastAutoSuccess = 0;
    let lastAutoAccount = "";
    const cancelAutoTimer = () => {
      if (autoTimer !== null) clearTimeout(autoTimer);
      autoTimer = null;
    };
    const armAutomaticSync = delay => {
      cancelAutoTimer();
      if (!syncForeground()) return;
      autoTimer = setTimeout(() => {
        autoTimer = null;
        runAutomaticSync();
      }, Math.max(1200, delay));
    };
    // Each category has its own persisted due time. Native scanning runs
    // after cloud work, outside the sync queue, so it cannot starve it.
    // App/process suspension defers execution, not the persisted deadline.
    const runAutomaticSync = () => {
      if (!syncForeground()) return;
      if (autoInFlight) { autoRecheckPending = true; return; }
      autoInFlight = true;
      let nextDelay = AUTO_SYNC_FALLBACK_MS, fyScope=null, scanScheduled=false;
      const delayTo = ms => {nextDelay=Math.min(nextDelay,Math.max(1200,ms));};
      const dueIn = (at,interval) => Math.max(0, Number(at||0)+interval-Date.now());
      const cycle=async()=>{
        await queued(async () => {
          if (!syncForeground()) return;
          const {state,auth,prefs}=await getSyncContext();
          if(!syncForeground())return;
          if(lastAutoAccount!==state.accountId){lastAutoAccount=state.accountId;lastAutoAttempt=0;lastAutoSuccess=0;}
          const scan=await storageGet([SCANNER_SYNC_CONFIG,SCANNER_SCAN_CONFIG,SCANNER_JOB,SCANNER_SYNC_STATUS,SCANNER_RECEIPT]);
          const preset=scan[SCANNER_SYNC_CONFIG];
          scanScheduled=!!(preset&&["producer","both","local"].includes(preset.role)&&scan[SCANNER_SCAN_CONFIG]?.mode!=="disabled");
          if(scanScheduled)delayTo(5*60000);
          if(!state.accountId||!auth.token||state.paused||state.automatic===false||!await cloudProviderSelected())return;
          const backoff=await getCloudBackoff();
          const backoffRemaining=Math.max(0,Number(backoff.until||0)-Date.now());
          if(backoffRemaining){delayTo(backoffRemaining);return;}
          // Ordinary settings/lists remain independent of private sync.
          try{
            if(anyListsActive(prefs)){await initializeSelectedLists(prefs);await armAndroidListUpload();}
            if(prefs.syncIntervalMinutes>0&&(!["off","manual"].includes(prefs.mode)||anyListsActive(prefs))){
              const interval=prefs.syncIntervalMinutes*60000;
              lastAutoAttempt=Math.max(lastAutoAttempt,Number(state.lastSyncAttemptAt||0));
              const remaining=dueIn(Math.max(Number(state.lastSyncAt||0),lastAutoSuccess),interval);
              const quiet=dueIn(lastAutoAttempt,AUTO_SYNC_QUIET_MS);
              if(remaining||quiet)delayTo(Math.max(remaining,quiet));
              else{
                lastAutoAttempt=Date.now();
                const result=await syncNowInternal();
                if(result?.ok)lastAutoSuccess=Date.now();
                delayTo(result?.ok?interval:AUTO_SYNC_QUIET_MS);
              }
            }
          }catch(error){await recordFailure(error,"Saved-list reconciliation failed").catch(()=>{});delayTo(AUTO_SYNC_QUIET_MS);}
          if(!syncForeground())return;
          // Private scanner checks use the last bound device receipt even if
          // ordinary settings or a quarantined list did not complete.
          try {
            const latest=await getSyncContext(),data=await storageGet([SCANNER_SYNC_CONFIG,SCANNER_SYNC_STATUS]);
            const config=data[SCANNER_SYNC_CONFIG],status=data[SCANNER_SYNC_STATUS];
            if(scannerConfigMatches(config,latest.state)){
              const interval=(config.interval||15)*60000;
              const bound=status?.scope===config.scope&&status?.cloudAccount===config.cloudAccount&&status?.deviceId===config.deviceId;
              const remain=dueIn(bound?status.lastCheckAt:0,interval);
              if(remain)delayTo(remain);
              else{
                await autoScannerRun().catch(()=>{});
                const recent=(await storageGet([SCANNER_SYNC_STATUS]))[SCANNER_SYNC_STATUS];
                delayTo(Math.max(60000,dueIn(recent?.lastCheckAt,interval)));
              }
            }
          }catch(_){delayTo(AUTO_SYNC_QUIET_MS);}
          try{
            const scope=scan[SCANNER_RECEIPT]?.key;
            if(scannerScope(scope)){
              const key=privateFyConfigKey(scope),consent=privateFyConsentKey(scope),d=await storageGet([key,consent]),c=d[key];
              if(d[consent]===true&&c?.scope===scope&&c.cloudAccount===state.accountId&&c.deviceId===state.deviceId){
                const remaining=dueIn(c.lastCheckAt,(c.interval||30)*60000);
                if(remaining)delayTo(remaining);
                else{fyScope=scope;delayTo(60000);}
              }
            }
          }catch(_){delayTo(AUTO_SYNC_QUIET_MS);}
        });
        // Shared For You uses runtime messages; invoke outside queued().
        if(fyScope&&syncForeground()){
          try{
            await window.DragonScriptQoL?.maybeSyncPrivateForYou?.();
          }catch(_){}
        }
        // No native scan on receiver/off, and no scan in a suspended renderer.
        if(scanScheduled&&syncForeground()){
          try{
            await runAndroidScannerSlice();
            const data=await storageGet([SCANNER_JOB,SCANNER_SYNC_CONFIG]),job=data[SCANNER_JOB],preset=data[SCANNER_SYNC_CONFIG];
            if(job?.key===preset?.scope&&["queued","running","waiting"].includes(job.phase))delayTo(Math.max(15000,Math.min(60000,(job.retryAt||0)-Date.now())));
          }catch(_){}
        }
      };
      // The active document owns automatic work across route/tab handoffs.
      // Shared storage is authoritative; do not create helper WebViews.
      Promise.resolve().then(cycle).catch(()=>{delayTo(AUTO_SYNC_QUIET_MS);}).finally(() => {
        autoInFlight=false;
        const recheck=autoRecheckPending;autoRecheckPending=false;
        armAutomaticSync(recheck?1200:nextDelay);
      });
    };
    // Called once when native Options closes/refreshes state. Re-read only
    // the current device preferences; a forced check never bypasses the
    // interval, account, visibility, or automatic-sync safeguards.
    window.__dsQolAndroidRecheckSyncSchedule = () => {
      if (!syncForeground()) return;
      if (autoInFlight) { autoRecheckPending = true; return; }
      armAutomaticSync(1200);
    };
    armAutomaticSync(1800);
    const onSyncVisibility = () => {
      if (!syncForeground()) {
        cancelAutoTimer();
        return;
      }
      // A 90-second list-settle timer may have fired while backgrounded.
      // Resume that pending list publish, but do not duplicate the user edit.
      armAndroidListUpload().catch(() => {});
      armAutomaticSync(1200);
    };
    document.addEventListener("visibilitychange", onSyncVisibility, {passive:true});
    window.addEventListener("ds-android-tab-lifecycle-v1", onSyncVisibility, {passive:true});
    window.addEventListener("ds-android-options-sync-v1", onSyncVisibility, {passive:true});
  }
})();
// === DS QOL ANDROID ACCOUNT SYNC HOTFIX END ===
