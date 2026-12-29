import 'android_compatibility_registry.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'android_private_storage.dart';
import 'qol_update_service.dart';

class JsBundleService extends ChangeNotifier {
  static const bundledExtensionVersion = '0.3.37';

  final QolUpdateService qolUpdates;
  final bool runtimeEnabled;

  String _cssContent = '';
  String _jsBundle = '';
  // DS_ANDROID_V065_EARLY_ACCOUNT_OBSERVER: refreshed with every verified QoL bundle.
  String _earlyCardTokenMainScript = '';
  String _extensionVersion = bundledExtensionVersion;
  // DS_ANDROID_V291_ASSET_TIMING: stage costs are only sampled when assets load.
  String _lastAssetLoadTiming = 'not-measured';
  String _optionsHtml = '';
  final Map<String, String> _optionsSupportText = {};
  bool _runtimeUsesDownloadedAssets = false;
  String _runtimeAssetSha = '';
  Future<void>? _optionsLoad;


  JsBundleService({required this.qolUpdates, this.runtimeEnabled = true});

  String get cssContent => _cssContent;
  String get jsBundle => _jsBundle;
  String get earlyCardTokenMainScript => _earlyCardTokenMainScript;
  String get extensionVersion => _extensionVersion;
  String get lastAssetLoadTiming => _lastAssetLoadTiming;
  String get optionsHtml => _optionsHtml;

  static const _androidMainWorldBridgeFiles = [
    'content/generation-metadata-bridge.js',
    'content/exact-message-counts-bridge.js',
  ];

  // Refreshed from manifest.css by update_android.ps1 on every Android build.
  // Keep every stylesheet in manifest order, not just content.css.
  static const _bundledCssFiles = [
    'assets/css/content.css',
    'assets/css/persona-manager.css',
    'assets/css/chat-bubble-themes.css',
    'assets/css/bot-organizer.css',
    'assets/css/rp-format-repair.css',
    'assets/css/android-app.css',
    'assets/css/chat-search.css',
    'assets/css/focus-mode.css',
    'assets/css/character-qol-profiles.css',
    'assets/css/remaining-styles.css',
    'assets/css/soundscapes.css',
    'assets/css/wiki-lorebook-importer.css',
    'assets/css/story-day-tracker.css',
    'assets/css/rp-state-tracker.css',
    'assets/css/explorer-base.css',
    'assets/css/memory-vault.css',
    'assets/css/explorer-covers.css',
    'assets/css/pagination.css',
    'assets/css/chat-index.css',
    'assets/css/rulebook-filter.css',
    'assets/css/lorebook-connections.css',
    'assets/css/story-reading-layout.css',
    'assets/css/ooc.css',
    'assets/css/model-quick-access.css',
    'assets/css/chat-lorebook-manager.css',
    'assets/css/private-lorebook-bridge.css',
    'assets/css/chat-smart-folders.css',
    'assets/css/chat-pins.css',
    'assets/css/chat-continuation.css',
    'assets/css/previously-chatted-indicator.css',
  ];

  static const _bundledJsFiles = [
    'assets/js/card-token-main.js',
    'assets/js/browser-api-compat.js',
    'assets/js/generation-metadata-loader.js',
    'assets/js/card-token-auth-loader.js',
    'assets/js/exact-message-counts-loader.js',
    'assets/js/tab-state-control.js',
    'assets/js/build-profile.js',
    'assets/js/platform-capabilities.js',
    'assets/js/core-settings-defaults.js',
    'assets/js/core.js',
    'assets/js/core-message-cache.js',
    'assets/js/core-storage-writers.js',
    'assets/js/background-worker-coordinator.js',
    'assets/js/compatibility.js',
    'assets/js/auto-afk.js',
    'assets/js/dom.js',
    'assets/js/runtime-kernel.js',
    'assets/js/runtime-plan.js',
    'assets/js/diagnostic-protocol.js',
    'assets/js/tab-diagnostics.js',
    'assets/js/ui-layout-fixes.js',
    'assets/js/chat-width-controls.js',
    'assets/js/accessibility.js',
    'assets/js/tag-aliases.js',
    'assets/js/local-tag-matching.js',
    'assets/js/listing-panel-position.js',
    'assets/js/opened-chats.js',
    'assets/js/chat-index.js',
    'assets/js/tags-nsfw.js',
    'assets/js/interface-runtime-tools.js',
    'assets/js/top-bar.js',
    'assets/js/model-selector.js',
    'assets/js/creator-favorites.js',
    'assets/js/creator-following.js',
    'assets/js/favorite-bots.js',
    'assets/js/saved-lists-overlay.js',
    'assets/js/later-bots.js',
    'assets/js/recommendation-helpers.js',
    'assets/js/cards.js',
    'assets/js/cards-safety.js',
    'assets/js/card-token-info.js',
    'assets/js/bot-archive.js',
    'assets/js/bot-backup.js',
    'assets/js/creator-workspace.js',
    'assets/js/lorebook-filter.js',
    'assets/js/rulebook-filter.js',
    'assets/js/rulebook-public-qol.js',
    'assets/js/lorebook-search-filter.js',
    'assets/js/lorebook-public-qol.js',
    'assets/js/my-chatbot-card-shortcuts.js',
    'assets/js/my-creations-view-memory.js',
    'assets/js/bulk-blocking.js',
    'assets/js/bot-blocking.js',
    'assets/js/auto-blocking.js',
    'assets/js/runtime-improvements.js',
    'assets/js/mobile-bot-organizer.js',
    'assets/js/mobile-listing-overflow.js',
    'assets/js/archive-website-link.js',
    'assets/js/chat-ui.js',
    'assets/js/ooc-composer.js',
    'assets/js/character-qol-profiles.js',
    'assets/js/android-app.js',
    'assets/js/chat-bubbles.js',
    'assets/js/chat-picture-core.js',
    'assets/js/custom-pictures-menu.js',
    'assets/js/chat-picture-editor-core.js',
    'assets/js/chat-picture-override-core.js',
    'assets/js/character-pictures.js',
    'assets/js/persona-pictures.js',
    'assets/js/picture-library.js',
    'assets/js/chat-format-compatibility.js',
    'assets/js/auto-voice.js',
    'assets/js/auto-images.js',
    'assets/js/message-options.js',
    'assets/js/chat-lorebook-recall.js',
    'assets/js/private-lorebook-storage.js',
    'assets/js/private-lorebook-auth.js',
    'assets/js/your-stats-native.js',
    'assets/js/private-lorebook-recovery.js',
    'assets/js/private-lorebook-archive-handoff.js',
    'assets/js/private-lorebook-archive-setup.js',
    'assets/js/composer-control.js',
    'assets/js/chat-stability.js',
    'assets/js/delete-guard.js',
    'assets/js/performance-mode.js',
    'assets/js/footer-manager.js',
    'assets/js/saved-chat-actions.js',
    'assets/js/list-fill.js',
    'assets/js/my-creations-auto-load.js',
    'assets/js/persona-rules.js',
    'assets/js/personas.js',
    'assets/js/lorebook-entries.js',
    'assets/js/creator-editor-privacy-guard.js',
    'assets/js/chat-rulebook-metadata.js',
    'assets/js/ooc.js',
    'assets/js/generation-metadata.js',
    'assets/js/update-toast.js',
    'assets/js/main-page-observer.js',
    'assets/js/main-diagnostics.js',
    'assets/js/main-scheduler-utils.js',
    'assets/js/main-message-mutations.js',
    'assets/js/feature-build-map.js',
    'assets/js/feature-lifecycle.js',
    'assets/js/daily-message-limit.js',
    'assets/js/main-dom-mutation-classifiers.js',
    'assets/js/main-route-recovery.js',
    'assets/js/main-message-edit-guards.js',
    'assets/js/main-card-mutation-classifiers.js',
    'assets/js/main-presentation-helpers.js',
    'assets/js/main-my-creations-block-guard.js',
    'assets/js/main-chat-menu-guards.js',
    'assets/js/main-chat-startup-guard.js',
    'assets/js/main-refresh-trackers.js',
    'assets/js/main-chat-history-batches.js',
    'assets/js/main-essential-chat-controls.js',
    'assets/js/main-lazy-history.js',
    'assets/js/main-creator-profile-quiet.js',
    'assets/js/main-blocked-refresh.js',
    'assets/js/main-route-change.js',
    'assets/js/main-storage-dirty-groups.js',
    'assets/js/on-demand-modules.js',
    'assets/js/main-feature-demand.js',
    'assets/js/main-chat-message-count.js',
    'assets/js/main-message-lane-runtime.js',
    'assets/js/main-critical-pass.js',
    'assets/js/main-slow-pass.js',
    'assets/js/main.js',
    'assets/js/main-startup.js',
  ];

  // APK-only composer optimization. Remote extension updates still own all
  // other modules and features. If the editor module changes shape, use it
  // unmodified rather than risk breaking a newer QoL release.
  // Desktop-only policy for Android's one-WebView runtime and Settings.
  // This does not erase synced desktop settings or user lists.

  // DS_ANDROID_V145_MODULE_POLICY: one allowlist shared with the in-app updater.
  // The desktop-only Archive Community Themes feature needs a browser worker.
  // Its saved settings are left untouched on Android.
  Future<String?> readAndroidOptionalModule(String relative) async {
    // The existing optional loader is also used by the Android foreground
    // scanner. These modules are pinned to QoL v0.3.33; details uses a reviewed compact adapter.
    if (relative == 'shared/android-scanner-runtime-v1') {
      if (!const {'0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_extensionVersion)) return null;
      const sources = <String,String>{
        'your-stats-details.js':'72eafe0b248e7fc9adaefc53cde9a4b8e8ba0961',
        'shared-your-stats-storage.js':'2239fe9ecafc223fe34255ec8ceb2e4f60d42663',
        'shared-your-stats-scan.js':'945a09c88c4663d04b49d305192f188224565f58',
      };
      final buffer = StringBuffer();
      for (final entry in sources.entries) {
        final raw = await rootBundle.loadString('assets/native/${entry.key}');
        final bytes = utf8.encode(raw.replaceAll('\r\n','\n'));
        final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'),...bytes]).toString();
        if (blob != entry.value) return null;
        buffer.writeln(raw);
      }
      return buffer.toString();
    }

    // DS_ANDROID_FLEXIBLE_OPTIONAL_V1: downloaded unknown modules must be
    // declared by the verified loader, not merely present in web resources.
    if (QolUpdateService.androidUnavailableOptionalModules.contains(relative)) {
      qolUpdates.noteOptionalModuleSkipped(relative, 'desktop-only module');
      return null;
    }
    if (qolUpdates.hasDownloadedBundle) {
      if (!qolUpdates.isVerifiedOptionalModulePath(relative)) return null;
    } else if (relative != 'content/persona-reader.js' &&
        !QolUpdateService.androidSupportedOptionalModules.contains(relative)) {
      return null;
    }
    String? source;
    if (qolUpdates.hasDownloadedBundle) {
      // The running main script must match the active downloaded version.
      // A mid-session QoL update should take effect after the next reload.
      if (qolUpdates.activeVersion != _extensionVersion ||
          !qolUpdates.webResourcePaths.contains(relative)) {
        return null;
      }
      source = await qolUpdates.readDownloadedText(relative);
    } else {
      // Future APK fallback bundles may include these optional assets.
      final asset = 'assets/js/${relative.substring('content/'.length)}';
      try {
        source = await rootBundle.loadString(asset);
      } catch (_) {
        return null;
      }
    }
    if (source == null || source.isEmpty || source.length > 2 * 1024 * 1024) {
      return null;
    }
    final rejected =
        QolUpdateService.optionalModuleRejectionReason(relative, source);
    if (rejected != null) {
      qolUpdates.noteOptionalModuleSkipped(relative, rejected);
      return null;
    }
    // DS_ANDROID_033_PRIVATE_ENGINE_V1: only the exact reviewed exporter is
    // adapted; unknown/future source keeps the original native fallback.
    if (relative == 'content/chat-export.js' &&
        AndroidPrivateStorage.supportsVersion(_extensionVersion)) {
      final normalized = source.replaceAll('\r\n', '\n');
      final bytes = utf8.encode(normalized);
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (AndroidCompatibilityRegistry.exportForeground.contains(_extensionVersion) &&
          blob == '36d652b2b05ef85d4e61897e20e847d31e0c7264') {
        return await rootBundle.loadString('assets/native/chat-export-foreground-activity.js');
      }
      if (AndroidCompatibilityRegistry.exportRulebook.contains(_extensionVersion) &&
          blob == '8d5c164aeee5b99aafc32c97fa77820ed2ef7455') {
        return await rootBundle.loadString('assets/native/chat-export-rulebook-state.js');
      }
      if (AndroidCompatibilityRegistry.exportRecovery.contains(_extensionVersion) &&
          ((_extensionVersion == '0.3.20' && blob == 'd299da8f0385297d0cfda5cb806bd63b25b205d8') ||
           (_extensionVersion == '0.3.21' && blob == '9e3a2d9f1676c729a92f409581dc4dfca7ae2c2e') ||
           (_extensionVersion == '0.3.22' && blob == '9c21725f94e0fbf24ebad52053ae14f3816f572b') ||
           (_extensionVersion == '0.3.23' && blob == 'ab76c7d7f0ee452ab5dd7658a1ad9eb5549ed7a1'))) {
        return await rootBundle.loadString('assets/native/chat-export-recovery.js');
      }
      if (AndroidCompatibilityRegistry.exportCurrent.contains(_extensionVersion) &&
          blob == 'f6ad7f16d062bc20af4f28b819a9866f1cc3d164') {
        // Explicit Memory snapshots and verified short checkpoint refresh;
        // native streaming and existing checkpoint database are preserved.
        return await rootBundle.loadString('assets/native/chat-export.js');
      }
      if (AndroidCompatibilityRegistry.exportGroupSpeakers.contains(_extensionVersion) &&
          blob == '55b263abfee66f0c0e17a4a906bf87ea14a4a0c8') {
        return await rootBundle.loadString('assets/native/chat-export-group-speakers.js');
      }
      if (AndroidCompatibilityRegistry.exportImageLinks.contains(_extensionVersion) &&
          blob == '968aa06be55ad19e81d27e0b00014a8f930c138f') {
        return await rootBundle.loadString('assets/native/chat-export-image-links.js');
      }
      if (AndroidCompatibilityRegistry.exportCheckpoint.contains(_extensionVersion) &&
          blob == '6be614c9bc44944f11499f5cafe548652f2b7b8a') {
        return await rootBundle.loadString('assets/native/chat-export-checkpoints.js');
      }
    }
    return _androidDesktopOnlySource(relative, source);
  }

  static String _androidDesktopOnlySource(String path, String source) {
    final file = path.replaceAll('\\', '/');
    // The modern account sync panel owns device rules, including Off.
    // Avoid mounting the obsolete duplicate dropdown for this reviewed source.
    if (file.endsWith('/feature-registry.js')) {
      final bytes = utf8.encode(source);
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (blob == '4fd7a04d3621a59d94700118841a4a0d26f6b182') {
      return source.replaceFirst(
        'if (!linked || document.getElementById("accountSyncMode")) return;',
        'if (!linked || document.getElementById("accountSyncSettingsMode") || document.getElementById("accountSyncMode")) return;',
      );
      }
    }
    if (file.endsWith('/options-archive-sync.js')) {
      // Android's host policy applies to both bundled and downloaded assets.
      // Never send merged definition text or historical revisions as public
      // evidence. Only a fresh, explicitly public observation may contribute
      // minimal identity metadata until upstream field provenance is available.
      if (!source.contains('function archiveUploadSavedCopyRecord(') ||
          !source.contains('function archiveUploadRevisionVerified(')) {
        return '// Unreviewed Archive transfer contract; sending unavailable.';
      }
      return source + r'''
const dsAndroidArchiveRevisionCheck=archiveUploadRevisionVerified;
archiveUploadRevisionVerified=function(entry,status,now=Date.now()){
  return status?.status==='available'&&status?.snapshot?.source==='character API'&&
    String(status.snapshot.fields?.visibility||'').trim().toLowerCase()==='public'&&
    dsAndroidArchiveRevisionCheck(entry,status,now);
};
archiveUploadSavedCopyRecord=function(entry,status){
  if(!archiveUploadRevisionVerified(entry,status))throw Error('Public observation not verified');
  const fields=status.snapshot.fields;
  const id=String(entry.id||'').trim();
  const stamp=Number(status.checkedAt);
  return {botId:id,savedAt:new Date(stamp).toISOString(),snapshot:{
    id,snapshotAt:stamp,firstSavedAt:stamp,lastSavedAt:stamp,lastAvailableAt:stamp,
    source:'character API',profileUrl:'https://spicychat.ai/chatbot/'+id,
    fields:botStatusArchiveExportFields({fields:{name:fields.name,creator:fields.creator,
      tags:fields.tags,visibility:'public'}}),
    coverage:['name','creator','tags','visibility'].filter(k=>k==='visibility'||!!fields[k]),
    publicHistory:[],statusObservation:{status:'available',checkedAt:stamp,httpStatus:200,reason:''}
  }};
};
''';
    }
    if (file.endsWith('/options-bot-status-recovery.js')) {
      // An upload acknowledgement for a public metadata projection is not a
      // verified recoverable copy of the entire private local archive record.
      // Keep local copies until the server can prove exact full preservation.
      if (source.contains('function blockedArchiveRemotePreservation(')) {
        return source + r'''
blockedArchiveRemotePreservation=function(archive,availability){
  return {safe:false,id:String(archive?.id||availability?.id||''),fingerprint:'',source:''};
};
''';
      }
    }
    if (file.endsWith('/lorebook-workflow.js')) {
      final start = source.indexOf('  async function bulkDelete() {');
      final end = start < 0 ? -1 : source.indexOf('  function findKeyword()', start);
      if (start < 0 || end <= start) {
        return '// Unreviewed Lorebook bulk action contract; native editor remains available.';
      }
      return source.replaceRange(start, end, r'''
  async function bulkDelete() {
    if (bulkBusy || DS.activeLorebookEntryImport || entryModalParts()) return setManagerStatus("Finish the current entry operation first.");
    const rows=selectedRows();
    if(rows.length!==1)return setManagerStatus("Select one entry at a time. Android requires native deletion confirmation.");
    try {
      await openRow(rows[0]);
      setManagerStatus("Use the native Delete control and verify the intended entry. QoL will not confirm deletion automatically.");
    } catch(error) {setManagerStatus(error?.message||String(error));}
  }

''');
    }
    if (file.endsWith('/core-storage-writers.js')) {
      // Native host now handles explicit additions/removals atomically.
      // An uncertain authoritative response must not trigger a stale fallback.
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      if (sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'),...bytes]).toString() == 'b4411f76e51a105f0fafc3d3c80c5b76811c84ab') {
        source = source.replaceAll('!response?.ok && DS.isNativeAndroidStorage?.() && navigator.locks?.request', 'false')
          .replaceAll('!response?.ok&&DS.isNativeAndroidStorage?.()&&navigator.locks?.request','false');
      }
    }
    if (file.endsWith('/card-workflow.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n', '\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (blob != '4b788cc91dd34f2e8a9db6c9e7f8c2d5e35a2c21' && blob != '4d8b6e011c226d5a67763e93cbcd727807db0b66') {
        return '// Unreviewed mobile card layout source.';
      }
      final start = source.indexOf('  function applyDensity(');
      final end = start < 0 ? -1 : source.indexOf('  function closeModal(', start);
      if (start < 0 || end <= start) {
        throw StateError('Reviewed mobile density anchors changed');
      }
      // Keep the shared density implementation, not desktop action handlers.
      return r'''(() => {
  const DS=window.DragonScriptQoL;
  if(!DS||DS.__androidDensityInstalled)return;
  DS.__androidDensityInstalled=true;
  let lastMode='',lastRoute='',lastRevision=-1;
  const style=document.createElement('style');
  style.textContent=''' + jsonEncode(r'''
@media (max-width: 600px) {
  html[data-ds-card-density="compact"] .ds-card-density-image { max-height: min(220px, 38vh) !important; object-fit: contain; }
  html[data-ds-card-density="dense"] .ds-card-density-image { max-height: min(150px, 28vh) !important; object-fit: contain; }
}
''') + r''';
  (document.head||document.documentElement).append(style);
''' + source.substring(start,end) + r'''
  DS.removeCardWorkflow=()=>{
    document.documentElement.removeAttribute('data-ds-card-density');
    DS.state.cardWorkflowWasActive=false;lastMode='';
  };
  DS.applyCardWorkflow=async()=>{
    const s=DS.state.settings||{},mode=['compact','dense'].includes(s.cardDensityMode)?s.cardDensityMode:'normal';
    if(!s.enabled||mode==='normal'||DS.isSingleChatPage?.()||DS.isBotProfilePage?.()){
      if(DS.state.cardWorkflowWasActive)DS.removeCardWorkflow();
      return;
    }
    const route=location.href,revision=Number(DS.state.domRevision||0);
    if(route===lastRoute&&revision===lastRevision&&mode===lastMode)return;
    lastMode=mode;lastRoute=route;lastRevision=revision;
    applyDensity(DS.collectCards?.()||[]);
    DS.state.cardWorkflowWasActive=true;
  };
})();
''';
    }
    if (file.endsWith('/chat-export.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'8aace193b874ffb61a0f3e8acf70678eddf0312a','54c74b637a92826f8ac1bc5e8cd2122624da8f14','53adbe29b734dd41326e3a3818ead8d33f79356f','932e97b6cadbc73349fc9cd9e1f62998dd10617d','97345f0301d3cf3b156bbc2605a86782e6661ce8','bd3f3905b2fb0a30b24b7361f22452cbfb4aafea','e61c9a2ad897383d52d46ecde18480d9b2b98341', 'dd4724b78542319e7311aaf7af09ca6a3b22d521','ecfcd701e9932b7c91f921d30e2a121cf6e0ba12','276b31ae3eb3da7bd9c543c2fef3026662740a03'}.contains(blob)) {
        const anchor = '    document.documentElement.appendChild(modal);';
        if (source.split(anchor).length != 2) {
          throw StateError('Reviewed Android export modal anchor changed');
        }
        source = source.replaceFirst(anchor, r'''    document.documentElement.appendChild(modal);
    if (DS.isNativeAndroidStorage?.() && window.flutter_inappwebview?.callHandler) {
      // Observe only direct removal of this modal, only while it exists.
      window.__dsAndroidExportModalObserver?.disconnect();
      const token=String(window.__spicyChatQolAndroidDocumentToken||'');
      const notify=visible=>{
        const sequence=(window.__dsAndroidExportModalSequence||0)+1;
        window.__dsAndroidExportModalSequence=sequence;
        try{Promise.resolve(window.flutter_inappwebview.callHandler('androidExportModalVisibility',token,sequence,visible)).catch(()=>{});}catch{}
      };
      const observer=new MutationObserver(()=>{
        if(modal.isConnected)return;
        observer.disconnect();
        if(window.__dsAndroidExportModalObserver!==observer)return;
        window.__dsAndroidExportModalObserver=null;
        notify(false);
      });
      window.__dsAndroidExportModalObserver=observer;
      observer.observe(document.documentElement,{childList:true});
      notify(true);
    }''');
      }
      if(blob=='276b31ae3eb3da7bd9c543c2fef3026662740a03'||blob=='bd3f3905b2fb0a30b24b7361f22452cbfb4aafea'||blob=='e61c9a2ad897383d52d46ecde18480d9b2b98341'||(blob=='dd4724b78542319e7311aaf7af09ca6a3b22d521'||blob=='ecfcd701e9932b7c91f921d30e2a121cf6e0ba12')){
        final replacements=<(String,String)>[
          (r'''      if(opts.fileHandle){writer=await opts.fileHandle.createWritable();}''',r'''
      if(DS.isNativeAndroidStorage?.()&&!disk){
        const ids=chatRouteIds(),route=exportRouteKey(),epoch=exportRouteEpoch();
        if(!hasExactExportConversation(ids)||!exportDataCurrent(data))throw Error("Conversation changed; file not opened.");
        const guard=()=>{if(!exportSameChat(ids)||route!==exportRouteKey()||epoch!==exportRouteEpoch()||DS.canStartForegroundWork?.()===false)throw Error("Conversation changed; export not confirmed.");};
        const call=async(action,extra={})=>{
          guard();
          const r=await chrome.runtime.sendMessage({type:"DS_ANDROID_CHAT_EXPORT_STREAM",...ids,action,...extra});
          if(!r?.ok)throw Error(r?.error||"Native export stream not confirmed.");
          return r;
        };
        const stage=await call("open");let bytesWritten=0;
        writer={
          async write(bytes){
            for(let index=0;index<bytes.length;index+=65536){
              const chunk=bytes.subarray(index,index+65536);
              let binary="";for(let i=0;i<chunk.length;i+=8192)binary+=String.fromCharCode(...chunk.subarray(i,i+8192));
              const r=await call("write",{id:stage.id,offset:bytesWritten,base64:btoa(binary)});
              bytesWritten+=chunk.length;
              if(r.bytes!==bytesWritten)throw Error("Native export acknowledgement mismatch.");
            }
          },
          async close(){await call("close",{id:stage.id,offset:bytesWritten,filename,mimeType:spec.mime});},
          async abort(){try{await call("abort",{id:stage.id});}catch{}}
        };
      }else if(opts.fileHandle){writer=await opts.fileHandle.createWritable();}
'''),
          (r'''      if(options.format==="json.gz"|| (largePreviewSkipped&&!DS.isNativeAndroidStorage?.()&&!window.flutter_inappwebview?.callHandler&&typeof window._dsRequestExport!=="function")){''',r'''      if(options.format==="json.gz"||largePreviewSkipped){'''),
          (r'''onProgress('File saved successfully. Checkpoint retained.');''',r'''onProgress(status.checkpoint?'File saved successfully. Checkpoint retained.':'File saved successfully.');'''),
          (r'''onProgress(`File not confirmed: ${message}. Saved capture retained; retry without fetching again.`);''',r'''onProgress(`File not confirmed: ${message}. ${status.checkpoint?'Saved capture retained.':'Keep this export window open to retry from memory.'}`);'''),
          (r'''    DS.state.chatExportLock = lock;''',r'''    DS.state.chatExportLock = lock;
    androidExportProgress(lock,"start");'''),
          (r'''    if(!lock?.activityId||!exportLockRouteCurrent(lock)||!DS.androidLifecycle?.managed)return;''',r'''    if(!lock?.activityId||!exportLockRouteCurrent(lock)||(!DS.androidLifecycle?.managed&&!DS.isNativeAndroidStorage?.()))return;'''),
          (r'''    lock.lastActivityAt=at;DS.androidLifecycle.activity("chat-export",lock.activityId,"touch");''',r'''    lock.lastActivityAt=at;DS.androidLifecycle?.activity("chat-export",lock.activityId,"touch");
    androidExportProgress(lock,"touch");'''),
          (r'''    lock.active = false;
    if (DS.state.chatExportLock === lock) {''',r'''    androidExportProgress(lock,"end");
    lock.active = false;
    if (DS.state.chatExportLock === lock) {'''),
          (r'''  function touchExportActivity(lock,force=false) {''',r'''  function androidExportProgress(lock,phase){
    if(!DS.isNativeAndroidStorage?.()||!lock?.activityId||!exportLockRouteCurrent(lock))return;
    const ids=chatRouteIds(),token=String(window.__spicyChatQolAndroidDocumentToken||"");
    if(!hasExactExportConversation(ids)||!token)return;
    Promise.resolve(window.flutter_inappwebview?.callHandler("androidExportProgress",token,lock.activityId,phase,ids.characterId,ids.conversationId)).catch(()=>{});
  }
  function touchExportActivity(lock,force=false) {'''),
        ];
        if(!replacements.every((pair)=>source.split(pair.$1).length==2))throw StateError('Reviewed Android export progress anchors changed');
        for (final pair in replacements) {
          source=source.replaceFirst(pair.$1,pair.$2);
        }
      }
      if(blob=='276b31ae3eb3da7bd9c543c2fef3026662740a03'||blob=='e61c9a2ad897383d52d46ecde18480d9b2b98341'||(blob=='dd4724b78542319e7311aaf7af09ca6a3b22d521'||blob=='ecfcd701e9932b7c91f921d30e2a121cf6e0ba12')){
        final captureReplacements=<(String,String)>[
          (r'''  async function loadAllMessagesViaApiLegacy({ settings, lock = null, onProgress = null } = {}) {''',r'''  async function loadAllMessagesViaApiLegacy({ settings, lock = null, onProgress = null, forceNew = false } = {}) {'''),
          (r'''      return loadAllMessagesViaApiLegacy({settings,lock,onProgress});''',r'''      return loadAllMessagesViaApiLegacy({settings,lock,onProgress,forceNew});'''),
          (r'''    let linksChecked=0, chainBreaks=0, lastExpectedPrev="", previousRaw=null;''',r'''    let linksChecked=0, chainBreaks=0, lastExpectedPrev="", previousRaw=null;
    let journal=null, journalIndex=0, restoredPages=0, journalError=false;
    const account=boundedMobile?await exportAccountScope():null;
    const accountGuard=async()=>{
      guard();
      if(account&&await exportAccountScope()!==account)throw Error("Native account changed; export stopped.");
      guard();
    };
    // Only export fields, never the full API response or native Memory/Rulebook data.
    const exportPage=data=>({
      num_messages:data.num_messages,
      userPersona:data.userPersona?{name:data.userPersona.name,avatar_url:data.userPersona.avatar_url,avatarUrl:data.userPersona.avatarUrl}:null,
      messages:data.messages.map(row=>{
        const out={};
        for(const k of ['id','prev_id','prevId','role','content','text','message','createdAt','created_at','image_url','media_file_id','is_nsfw','image_prompt','is_alternative'])
          if(Object.hasOwn(row,k)&&(row[k]==null||['string','number','boolean'].includes(typeof row[k])))out[k]=row[k];
        out.images=collectExportImageLinks(row);
        return out;
      })
    });
    const captureCall=async(action,extra={})=>{
      await accountGuard();
      if(lock?.cancelled)throw Error("Export cancelled");
      const reply=await chrome.runtime.sendMessage({type:"DS_ANDROID_CHAT_EXPORT_CAPTURE",...ids,scope:account,head:journal,action,...extra});
      await accountGuard();
      if(!reply?.ok)throw Error("Local export checkpoint not confirmed.");
      return reply;
    };
    const commitPage=async(data,cursor)=>{
      if(!journal)return;
      try{
        const r=await captureCall("append",{index:journalIndex,cursor,data:JSON.stringify(exportPage(data))});
        if(r.index!==journalIndex)throw Error("Checkpoint acknowledgement mismatch.");
        journalIndex++;
      }catch(error){await accountGuard();journal=null;journalError=true;}
    };'''),
          (r'''          expectedCount = Math.max(0, Number(data?.num_messages || 0));
          persona = data?.userPersona || null;
          absorb(data);''',r'''          await accountGuard();
          expectedCount = Math.max(0, Number(data?.num_messages || 0));
          persona = data?.userPersona || null;
          absorb(data);'''),
          (r'''          lastId = reachedStart ? "" : String(oldest?.id || "").trim();
          onProgress?.({''',r'''          lastId = reachedStart ? "" : String(oldest?.id || "").trim();
          if(boundedMobile&&account&&rawRows.length&&recoveryRepairPrefix(rawRows,String(rawRows[0]?.id||""),new Set()).length===rawRows.length){
            try{
              const first=JSON.stringify(exportPage(data));
              journal=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(first))),b=>b.toString(16).padStart(2,"0")).join("");
              if(forceNew&&confirm("Clear locally saved export pages for this conversation only? This does not delete any SpicyChat messages or other QoL data.")){
                await captureCall("clear-conversation",{confirmed:true});
              }
              const saved=await captureCall("open");
              if(!Number.isInteger(saved.count)||saved.count<0||saved.count>400)throw Error("Invalid checkpoint count.");
              if(saved.count===0){
                if(confirm("Save private export pages on this device so an interrupted export can resume? Only this conversation is stored locally. You can remove them using Fresh API capture."))await commitPage(data,"");
                else journal=null;
              }else if(!forceNew&&saved.count>1&&confirm("Resume locally saved export pages for this exact conversation? The current first page matches. Older edits may not be detected; Cancel fetches fresh history.")){
                journalIndex=1;
                for(let i=1;i<saved.count&&!reachedStart&&lastId;i++){
                  const r=await captureCall("read",{index:i});
                  const page=JSON.parse(r.data);
                  const rows=page.messages;
                  if(r.cursor!==lastId||!Array.isArray(rows)||!rows.length||!lastExpectedPrev||
                    recoveryRepairPrefix(rows,lastExpectedPrev,rawIds).length!==rows.length||
                    rawIds.size+rows.length>20000||capturedTextChars>=16*1024*1024)throw Error("Saved page no longer matches verified history.");
                  absorb(page);pages++;journalIndex++;restoredPages++;
                  reachedStart=apiRowStartsConversation(rows.at(-1));
                  lastId=reachedStart?"":String(rows.at(-1).id);
                  touchExportActivity(lock);
                }
                if(journalIndex!==saved.count)throw Error("Saved capture has extra pages.");
              }else if(saved.count===1&&!forceNew){journalIndex=1;}
              else{journal=null;}
            }catch(error){await accountGuard();journal=null;journalError=true;if(restoredPages)throw Error("Saved export checkpoint could not be verified. Use Fresh API capture.");}
          }
          onProgress?.({'''),
          (r'''        const rawBefore = rawIds.size;
        absorb(data);''',r'''        await accountGuard();
        const rawBefore = rawIds.size;
        const previousCursor=lastId;
        const durablePage=journal&&lastExpectedPrev&&recoveryRepairPrefix(rawRows,lastExpectedPrev,rawIds).length===rawRows.length;
        absorb(data);'''),
          (r'''        const nextCursor = reachedStart ? "" : String(oldest?.id || "").trim();

        onProgress?.({''',r'''        const nextCursor = reachedStart ? "" : String(oldest?.id || "").trim();
        if(durablePage)await commitPage(data,previousCursor);
        else if(journal){journal=null;journalError=true;}

        onProgress?.({'''),
          (r'''        source: "api",
        expectedCount,
        reportedDifference,''',r'''        source: "api",
        androidCapturePages:journalIndex,androidRestoredPages:restoredPages,androidCaptureInterrupted:journalError,
        expectedCount,
        reportedDifference,'''),
          (r'''      if (DS.isNativeAndroidStorage?.() && !status?.checkpoint) countNote.textContent = "Android captures are held in memory; they cannot resume after closing or reloading. SpicyChat’s native count may differ from the active conversation chain.";''',r'''      if (DS.isNativeAndroidStorage?.() && !status?.checkpoint) countNote.textContent = status?.androidCapturePages ? `Local export journal: ${status.androidCapturePages} verified linked pages saved${status.androidRestoredPages?`; ${status.androidRestoredPages} restored`:""}${status.androidCaptureInterrupted?"; further checkpoint writes not confirmed":""}. Reopening API export can resume matching pages; Fresh API capture refetches older history.` : "No local export checkpoint confirmed. Capture is held in memory. SpicyChat’s native count may differ from the active conversation chain.";'''),
        ];
        if (blob=='276b31ae3eb3da7bd9c543c2fef3026662740a03') {
          // The reviewed 0.3.38 legacy wrapper carries boundedLocal and retries
          // only on foreground interruption. Keep that behavior and forward
          // forceNew through both entry points.
          captureReplacements[0] = (
            '  async function loadAllMessagesViaApiLegacy({ settings, lock = null, onProgress = null, boundedLocal=false } = {}) {',
            '  async function loadAllMessagesViaApiLegacy({ settings, lock = null, onProgress = null, boundedLocal=false, forceNew=false } = {}) {');
          captureReplacements[1] = (
            '      return loadLegacyExportWithRecovery({settings,lock,onProgress});',
            '      return loadLegacyExportWithRecovery({settings,lock,onProgress,forceNew});');
          const bounded = 'return loadLegacyExportWithRecovery({settings,lock,onProgress,boundedLocal:true});';
          if (source.split(bounded).length != 2) throw StateError('Reviewed bounded export wrapper changed');
          source=source.replaceFirst(bounded,'return loadLegacyExportWithRecovery({settings,lock,onProgress,boundedLocal:true,forceNew});');
        }
        if(!captureReplacements.every((pair)=>source.split(pair.$1).length==2))throw StateError('Reviewed Android capture anchors changed');
        for(final pair in captureReplacements){source=source.replaceFirst(pair.$1,pair.$2);}
      }
      return source;
    }
    if (file.endsWith('/premium-notifications.js')) {
      final bytes=utf8.encode(source.replaceAll('\r\n','\n'));
      final blob=sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'),...bytes]).toString();
      if(blob=='f0c312e0500b0404a329116f93b813787de49a2c'||(blob=='175954e76886e89742cba91bf5da54d0ea56910b'||blob=='615700ecacc924738728dd08f7ce4659d90ba692')){
        const anchor='  DS.hidePremiumStuff = function hidePremiumStuff() {';
        const sweep=r"""    DS.qsa("button, a, [role='dialog'], [class*='modal'], [class*='popup']").forEach(el => {""";
        if(source.split(anchor).length==2 && source.split(sweep).length==2){
          source=source.replaceFirst(anchor,r'''
  let androidPremiumSweepAt=-Infinity, androidPremiumRoute="";
  DS.hidePremiumStuff = function hidePremiumStuff() {''')
            .replaceFirst(sweep,r'''    // Direct selectors and popup repairs above still run immediately.
    const androidSweepRoute=location.pathname+location.search;
    const androidSweepAt=performance.now();
    if(androidSweepRoute===androidPremiumRoute&&androidSweepAt-androidPremiumSweepAt<800)return;
    androidPremiumRoute=androidSweepRoute;androidPremiumSweepAt=androidSweepAt;
    DS.qsa("button, a, [role='dialog'], [class*='modal'], [class*='popup']").forEach(el => {''')
            .replaceFirst('    if (!settings.hidePremium) {',
                '    if (!settings.hidePremium) {\n      androidPremiumSweepAt=-Infinity;')
            .replaceFirst('    if (!settings.enabled) {\n      restorePremiumVisibility();',
                '    if (!settings.enabled) {\n      androidPremiumSweepAt=-Infinity;\n      restorePremiumVisibility();');
        }
      }
      return source;
    }
    if (file.endsWith('/options-account-sync.js')) {
      final bytes=utf8.encode(source.replaceAll('\r\n','\n'));
      final blob=sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'),...bytes]).toString();
      if(blob=='71586249b2f82243c79c2bd65a09d07a5c730c9d'||(blob=='c60014fe7443dd73d9c1917086c722d1951f5f2e'||blob=='2cd097873cf8ddab790d940d9a94039239553fcc'||blob=='8baa47d0442ea0e295744f1339235523caed1744')){
        if (blob=='8baa47d0442ea0e295744f1339235523caed1744') {
          const control=r'    $("accountSyncCausalScanner").addEventListener("change",()=>{causalDirty=true;});';
          if(source.split(control).length!=2)throw StateError('Reviewed causal scanner control changed');
          source=source.replaceFirst(control,control+r'''
    $("accountSyncCausalScanner").disabled=true;
    $("accountSyncCausalScanner").parentElement?.append(" — Causal format is not supported by this Android bridge yet.");
''');
        }
        const auditAnchor=r'''  lines.push("Cloud totals combine published device journals; they do not prove the phone downloaded changes. Sizes exclude database overhead, revision history and Cloudflare billing overhead. No data was deleted.");''';
        if(source.split(auditAnchor).length!=2)throw StateError('Reviewed cloud audit anchor changed');
        source=source.replaceFirst(auditAnchor,r'''
  const blocked=result.lists?.blockedBots;
  if(blocked?.proposedRemovals!=null){
    lines.push(`Blocked list reconciliation (read-only): primary ${blocked.primaryMembers}, mirror ${blocked.mirrorMembers} (${blocked.mirrorOnly} mirror-only, ${blocked.primaryOnly} primary-only); mirror present: ${blocked.mirrorPresent}.`);
    lines.push(`Proposed removals ${blocked.proposedRemovals}: remote-only tombstones ${blocked.remoteOnlyTombstones}, local-only ${blocked.localOnlyTombstones}, both ${blocked.bothTombstones}. Unaccounted local members ${blocked.unaccountedLocal}; missing local journal entries ${blocked.localJournalMissing}; previously observed but now missing ${blocked.localJournalMissingFromList}.`);
    lines.push(`Pending additions/removals ${blocked.pendingAdditions}/${blocked.pendingRemovals}; cloud-only additions ${blocked.cloudOnlyAdditions}. Native revision ${result.localStorageRevision}, last acknowledged local revision ${result.lastLocalStorageRevision}, cloud list revision ${result.lastListRevision}.`);
    if(blocked.quarantine)lines.push(`Quarantined: ${blocked.quarantine}. Do not reset or approve mass removals. Compare this report and local list backups on the PC and phone before reconciling individual confirmed operations.`);
  }
'''+auditAnchor);
        const verifyStart = '  async function verifyNative(){';
        const verifyEnd = '  async function apply(role){';
        if(source.split(verifyStart).length!=2 || source.split(verifyEnd).length!=2) {
          throw StateError('Reviewed scanner account anchors changed');
        }
        final start=source.indexOf(verifyStart), end=source.indexOf(verifyEnd);
        source=source.replaceRange(start,end,r'''  async function verifyNative(){
    const r=await runtimeMessageWithTimeout({type:"DS_QOL_SYNC_SCANNER_VERIFY_ACCOUNT"},35000);
    if(!r?.ok||! /^[a-f0-9]{64}$/.test(r.receipt?.key||""))throw Error(r?.message||r?.error||"Native SpicyChat account could not be verified. Check the active signed-in page.");
    return r.receipt.key;
  }
''');
        source=source.replaceAll('Open SpicyChat or Your Stats to verify the account before enabling sharing.',
            'Verify the active signed-in SpicyChat page before enabling sharing.')
          .replaceAll('Open a signed-in SpicyChat tab or connect Your Stats first.',
            'The active SpicyChat account could not be verified.');
        const refreshAnchor=r'''  $("accountSyncScannerRefresh").addEventListener("click",()=>void refresh());''';
        if(source.split(refreshAnchor).length!=2)throw StateError('Reviewed scanner refresh anchor changed');
        source=source.replaceFirst(refreshAnchor,r'''  $("accountSyncScannerRefresh").addEventListener("click",async()=>{
    if(busy)return;
    busy=true;buttons();line("Checking the active SpicyChat account…");
    let failure=null;
    try{await verifyNative();}catch(e){failure=e.message;}
    finally{busy=false;await refresh().catch(()=>{});buttons();if(failure)line(failure);}
  });''');
        const jobButtonGuard = r'''    for(const b of host.querySelectorAll("button"))b.disabled=busy||(!serviceReady&&b.id!=="accountSyncScannerRefresh");''';
        if(source.split(jobButtonGuard).length!=2)throw StateError('Reviewed scanner button guard changed');
        source=source.replaceFirst(jobButtonGuard,jobButtonGuard+r'''
    for(const b of host.querySelectorAll("[data-android-scanner-job] button,[data-android-scanner-job] input"))b.disabled=busy||!serviceReady||!["producer","both","local"].includes(state?.role);''');
        const controlsAnchor = r'''  $("accountSyncScannerPresets").addEventListener("click",e=>{''';
        if(source.split(controlsAnchor).length!=2)throw StateError('Reviewed scanner controls anchor changed');
        source=source.replaceFirst(controlsAnchor,r'''  const androidJobs=document.createElement("div");androidJobs.className="sub-card";androidJobs.dataset.androidScannerJob="1";
  const androidJobStatus=document.createElement("p");androidJobStatus.setAttribute("role","status");
  const androidJobsTitle=document.createElement("strong");androidJobsTitle.textContent="Android scanner jobs";
  androidJobs.append(androidJobsTitle,androidJobStatus);
  const getJobs=()=>storageGet(["dsqScannerSyncConfigV1","dsqIdleReadConfigV1","dsqSharedScannerJobV2","dsqIdleReadStatusV1","dsqSharedScannerCommandV2","dsqAndroidScannerLastScanV1"]);
  const roleCanScan=c=>["producer","both","local"].includes(c?.role);
  async function refreshJobs(){
    const d=await getJobs(),cfg=d.dsqIdleReadConfigV1,role=d.dsqScannerSyncConfigV1,j=d.dsqSharedScannerJobV2,cmd=d.dsqSharedScannerCommandV2;
    androidJobStatus.textContent=!roleCanScan(role)?"Receive-only or disabled. No native scanning.":j?.key===role.scope?j.phase+" · "+Object.entries(j.tasks||{}).map(([t,v])=>t+": "+v.state+" ("+(v.done||0)+")").join(" · "):"No queued scan. Runs only while the app is visible.";
    if(roleCanScan(role)&&cmd?.key===role.scope&&cmd.id!==d.dsqAndroidScannerLastScanV1?.command)androidJobStatus.textContent="Command queued: "+cmd.type+". Return to SpicyChat to continue.";
    for(const b of androidJobs.querySelectorAll("button"))b.disabled=!serviceReady||!roleCanScan(role)||busy;
    deepCheck.checked=cfg?.history===true;deepCheck.disabled=!serviceReady||!roleCanScan(role)||busy;
  }
  const deepLabel=document.createElement("label"),deepCheck=document.createElement("input");deepCheck.type="checkbox";deepLabel.append(deepCheck,document.createTextNode(" Allow deep history and compact native evidence on this device"));androidJobs.append(deepLabel);
  const jobButton=(label,fn)=>{const b=document.createElement("button");b.type="button";b.textContent=label;b.addEventListener("click",()=>void fn().catch(e=>{androidJobStatus.textContent=String(e.message||e).slice(0,200);}));androidJobs.append(b);return b;};
  async function queueJob(type,plan,tasks){
    if(busy)return;busy=true;buttons();
    try{
      const key=await verifyNative(),d=await getJobs(),r=d.dsqScannerSyncConfigV1,c=d.dsqIdleReadConfigV1;
      if(!roleCanScan(r)||r.scope!==key||c?.key!==key||c.mode==="disabled")throw Error("Choose a scanning preset for this verified account first.");
      if(type==="run"&&tasks.includes("history")&&c.history!==true)throw Error("Enable deep history first.");
      const cmd={id:crypto.randomUUID(),key,type,plan,tasks};
      const writes={dsqSharedScannerCommandV2:cmd};
      // Explicit job selection can re-enable the metadata task disabled by older Android builds.
      if(type==="run"&&tasks.includes("metadata")&&c.metadata===false)writes.dsqIdleReadConfigV1={...c,metadata:true};
      if(!await storageSet(writes))throw Error("Could not save scanner command.");
      androidJobStatus.textContent="Command saved. Return to SpicyChat to continue.";
    }finally{busy=false;buttons();await refreshJobs().catch(()=>{});}
  }
  deepCheck.addEventListener("change",()=>void (async()=>{
    const requested=deepCheck.checked;try{
      const key=await verifyNative(),d=await getJobs(),c=d.dsqIdleReadConfigV1,r=d.dsqScannerSyncConfigV1;
      if(!roleCanScan(r)||r.scope!==key||c?.key!==key||c.mode==="disabled")throw Error("Choose a scanning preset first.");
      if(!await storageSet({dsqIdleReadConfigV1:{...c,history:requested}}))throw Error("Could not save device permission.");
      await refreshJobs();
    }catch(e){await refreshJobs().catch(()=>{});androidJobStatus.textContent=String(e.message||e).slice(0,200);}
  })());
  jobButton("Quick onboarding",()=>queueJob("run","quick",["local","favorites","metadata"]));
  jobButton("Lightweight enrichment",()=>queueJob("run","staged",["local","favorites","collections","inventory","metadata"]));
  jobButton("Deep history",()=>queueJob("run","staged",["local","favorites","collections","inventory","metadata","history"]));
  jobButton("Pause scan",()=>queueJob("pause"));
  jobButton("Resume scan",()=>queueJob("resume"));
  jobButton("Cancel scan",()=>queueJob("cancel"));
  host.append(androidJobs);
  chrome.storage.onChanged.addListener((c,a)=>{if(a==="local"&&(c.dsqScannerSyncConfigV1||c.dsqIdleReadConfigV1||c.dsqSharedScannerJobV2||c.dsqIdleReadStatusV1||c.dsqSharedScannerCommandV2||c.dsqAndroidScannerLastScanV1))void refreshJobs().catch(()=>{});});
  void refreshJobs().catch(()=>{});
  $("accountSyncScannerPresets").addEventListener("click",e=>{''');
        // The count-only audit adds no IDs or sensitive account data.
        const line='  lines.push("Cloud totals combine published device journals;';
        if(source.split(line).length!=2)throw StateError('Reviewed cloud audit anchor changed');
        source=source.replaceFirst(line,r'''  for(const [name,row] of Object.entries(result.lists||{})){
          if(!row.quarantine&&!row.proposedRemovals&&!row.unaccountedLocal)continue;
          lines.push(`${name}: proposed removals ${row.proposedRemovals||0}, unaccounted local ${row.unaccountedLocal||0}, cloud-only additions ${row.cloudOnlyAdditions||0}, local journal ${row.localJournalMembers||0}, local tombstones ${row.localTombstones||0}, pending adds/removes ${row.pendingAdditions||0}/${row.pendingRemovals||0}. ${row.quarantine||""}`);
        }
        lines.push(`Revision: cloud ${result.revision}; last downloaded settings/list ${result.lastSettingsRevision??"?"}/${result.lastListRevision??"?"}; local/acknowledged ${result.localStorageRevision??"?"}/${result.lastLocalStorageRevision??"?"}.`);
        lines.push("Quarantined removals require manual membership review. Keep both devices' existing lists; do not reset sync.");
  lines.push("Cloud totals combine published device journals;''');
      }
      return source;
    }
    if (file.endsWith('/community-feedback.js')) {
      return '// Browser-extension reminders are unavailable in the Android APK.';
    }
    if (file.endsWith('/report-link-collector.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'a671145bd987859f1c4b4be0cc3277cdb412dc24','54d494dd7ff17d0090f9f6b5c8ca1f123d2dc0fa'}.contains(blob)) {
        if (source.split(r'''    if (nativeAndroid()) return androidMessage(message);''').length == 2) {
          source = source.replaceFirst(r'''    if (nativeAndroid()) return androidMessage(message);''', r'''    if (nativeAndroid() && !window.__spicyChatQolAndroidApp) return androidMessage(message);''');
        }
      }
      return source;
    }
    if (file.endsWith('/report-links-card.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (blob == '16ffb3a0e1a8af065184942e6639a70a43bc9b92') {
        if (source.split(r'''  if (typeof nativeAndroidOptionsStorage === "function" && nativeAndroidOptionsStorage()) {
    const operation = async () => {''').length == 2) {
          source = source.replaceFirst(r'''  if (typeof nativeAndroidOptionsStorage === "function" && nativeAndroidOptionsStorage()) {
    const operation = async () => {''', r'''  if (typeof nativeAndroidOptionsStorage === "function" && nativeAndroidOptionsStorage() && !window.__dsAndroidNativeReportLinks) {
    const operation = async () => {''');
        }
        source = 'window.__dsAndroidNativeReportLinks = true;\n$source';
      }
      return source;
    }
    if (file.endsWith('/generation-metadata.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'0b5ea655035b2deeadd0f61802bdc1ad09ae10ec','855a3e0676166dba13df4619c5cf93c1e53a8962','01251a9a0a448e44ac129c8f5780284e9275ca13','788523d2ed454d72089741955b402e59ff25fb70','f9596be1636de584c43160ad9ac0b19dee68254d','e8b4fb838f492c690b0158c14ef5e41473739276'}.contains(blob)) {
        const replacements = <(String, String)>[
          (r'''      const reply = refs.length ? await new Promise(resolve => {
        let done=false; const timer=setTimeout(()=>finish(null),8000);
        function finish(value){if(done)return;done=true;clearTimeout(timer);resolve(value);}
        try {chrome.runtime.sendMessage({type:"DSQ_MESSAGE_METADATA_LOOKUP",accountScope:identity.scope,importedScope:identity.importedScope,conversationId:state.conversationId,refs},value=>finish(chrome.runtime.lastError?null:value));}catch{finish(null);}
      }) : {ok:true,rows:[]};''', r'''      const reply = await (async()=>{
        if(!refs.length)return {ok:true,rows:[]};
        if(!/^[a-f0-9]{64}$/.test(identity.scope||'')||!valid())return {ok:false};
        const ledgerReply=await new Promise(resolve=>{
          let done=false;const timer=setTimeout(()=>finish(null),8000);
          function finish(v){if(done)return;done=true;clearTimeout(timer);resolve(v);}
          try{chrome.runtime.sendMessage({type:'DSQ_MESSAGE_METADATA_LOOKUP',accountScope:identity.scope,conversationId:state.conversationId,refs},v=>finish(chrome.runtime.lastError?null:v));}catch{finish(null);}
        });
        if(!valid())return {ok:false};
        const ledgerRows=Array.isArray(ledgerReply?.rows)&&ledgerReply.ok===true?new Map(ledgerReply.rows.map(r=>[r.id+':'+r.createdAt,r])):new Map();
        const key=`dsqModelRecovery:${identity.scope}:${state.conversationId}`;
        const data=await DS.storageGet([key],{strict:true});
        const pending=data?.[key]??{};
        if(!data||typeof data!=='object'||Array.isArray(data)||!pending||typeof pending!=='object'||Array.isArray(pending)||Object.keys(pending).length>128||!valid())return {ok:false};
        const rows=[];
        for(const ref of refs){
          const exact=r=>r&&r.id===ref.id&&r.conversationId===state.conversationId&&r.role==='bot'&&r.accountScope===identity.scope&&historicalTime(r.createdAt)===ref.createdAt;
          const local=records[ref.id], queued=pending[ref.id+':'+ref.createdAt];
          const prior=exact(local)?local:null, saved=exact(queued)&&queued.modelResponseObserved===true?queued:null;
          const retained=ledgerRows.get(ref.id+':'+ref.createdAt);
          const durable=exact(retained)&&retained.modelResponseObserved===true?retained:null;
          if(!prior&&!saved&&!durable)continue;
          const row={id:ref.id,conversationId:state.conversationId,createdAt:ref.createdAt,role:'bot',accountScope:identity.scope};
          for(const field of historicalFields){
            const a=prior?.[field], b=field==='toolkitModel'?null:saved?.[field], c=field==='toolkitModel'?null:durable?.[field];
            const safe=v=>typeof v==='string'&&/^[a-z0-9][a-z0-9 ._:/+()\-]{0,159}$/i.test(v);
            const labels=[a,c,b].filter(safe);
            if(labels.length)row[field]=labels[0];
            if(new Set(labels).size>1)row.conflictingModel=true;
          }
          if(prior?.conflictingModel||saved?.conflictingModel||durable?.conflictingModel)row.conflictingModel=true;
          if(historicalFields.some(field=>row[field])||row.conflictingModel)rows.push(row);
        }
        return {ok:true,rows};
      })();'''),
          (r'''if(label&&toolkitWanted.size<64&&''', r'''if(!DS.isNativeAndroidStorage?.()&&label&&toolkitWanted.size<64&&'''),
        ];
        if (!replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed Android adapter anchors changed: content/generation-metadata.js');
        }
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      return source;
    }

    if (file.endsWith('/native-memory-probe.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (blob == '70705ae74edb1ef91fa9be43e27f672bdfbf34c0') {
        const manualAnchor = r"""count=0;const job=check(id);""";
        const checkAnchor = r"""async function check(id){""";
        const requestAnchor = r"""type:'DS_NATIVE_MEMORY_PROBE',conversationId:id,authToken:token,qualityRequested:enabled&&capability('savedMemoryQuality'),""";
        if ([manualAnchor,checkAnchor,requestAnchor].any((a)=>source.split(a).length!=2)) {
          throw StateError('Reviewed .37 Memory anchors changed');
        }
        source = source.replaceFirst(manualAnchor,'count=0;const job=check(id,true);')
          .replaceFirst(checkAnchor,'async function check(id,manual=false){')
          .replaceFirst(requestAnchor,"type:'DS_NATIVE_MEMORY_PROBE',conversationId:id,authToken:token,manual,qualityRequested:enabled&&capability('savedMemoryQuality'),");
      }
      if (blob == 'a9af3ee732f73acc7dcd82923ba62767bb882ff8') {
        const replacements = <(String, String)>[
          (r"""count=0;const job=check(id);""", r"""count=0;const job=check(id,true);"""),
          (r"""async function check(id){""", r"""async function check(id,manual=false){"""),
          (r"""const token=captured||await getAuth();""", r"""const token=captured; // Android requires live captured session; no storage token scan."""),
          (r"""type:'DS_NATIVE_MEMORY_PROBE',conversationId:id,authToken:token,qualityRequested:enabled&&capability('savedMemoryQuality'),""", r"""type:'DS_NATIVE_MEMORY_PROBE',conversationId:id,authToken:token,manual,qualityRequested:enabled&&capability('savedMemoryQuality'),"""),
        ];
        if (!replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed .23 Memory anchors changed');
        }
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      if (blob == '1d850545d53a9b68b5195dd63c5215c6ea15c354') {
        const replacements = <(String, String)>[
          (r'''let lastObservation=null,lastAttempt=null;''', r'''let lastObservation=null,lastAttempt=null,observedAccountScope='';
  function clearNativeMemoryObservation(){++sequence;lastObservation=null;lastAttempt=null;observedAccountScope='';lastSuccessfulCheck=0;paintMemoryIndicator();}'''),
          (r'''count=0;void check(id).catch(()=>{});paintMemoryIndicator();return {ok:true,status:'started'};''', r'''count=0;void check(id,true).catch(()=>{});paintMemoryIndicator();return {ok:true,status:'started'};'''),
          (r'''  async function check(id){
    if(!canStart())return;''', r'''  async function check(id,manual=false){
    if(!canStart()||(!manual&&!enabled))return;'''),
          (r'''      const captured=await getCapturedAuth(id);
      const token=captured||await getAuth();''', r'''      const DS=window.DragonScriptQoL;
      const identity=await DS?.readObservedAccountScope?.();
      if(!current()||signal!==sequence||route!==id||activeConversation()!==id)return;
      if(!/^[a-f0-9]{64}$/.test(identity?.scope||'')){lastObservation=null;lastAttempt=null;publish({ok:false,status:'auth-not-ready'});return;}
      if(observedAccountScope!==identity.scope){lastObservation=null;lastAttempt=null;lastSuccessfulCheck=0;observedAccountScope=identity.scope;}
      const captured=await getCapturedAuth(id);
      // Do not use a possibly stale browser-storage token for a native read.
      const token=captured;'''),
          (r'''type:'DS_NATIVE_MEMORY_PROBE',conversationId:id,authToken:token,qualityRequested:enabled,''', r'''type:'DS_NATIVE_MEMORY_PROBE',conversationId:id,authToken:token,qualityRequested:enabled,manual,accountScope:identity.scope,'''),
          (r'''      const retryAfterMs=Math.max(0,Math.min(1800000,Number(response?.retryAfterMs)||0));''', r'''      const after=await DS?.readObservedAccountScope?.();
      if(!current()||signal!==sequence||route!==id||activeConversation()!==id)return;
      if(after?.scope!==identity.scope){clearNativeMemoryObservation();return;}
      const retryAfterMs=Math.max(0,Math.min(1800000,Number(response?.retryAfterMs)||0));'''),
          (r'''        baseline:!!response?.baseline,changed:!!response?.changed,''', r'''        baseline:!!response?.baseline,changed:!!response?.changed,comparisonAvailable:response?.comparisonAvailable===true,'''),
          (r'''      observed&&!observed.baseline?''', r'''      observed&&observed.comparisonAvailable&&!observed.baseline?'''),
          (r'''    chrome.storage.local.set({'dsNativeMemoryProbeLastResultV1':metadata},()=>{void chrome.runtime.lastError;});''', r'''    // Keep count-only observations in the current native document, not a shared cross-account last-result slot.'''),
          (r'''  document.addEventListener('visibilitychange',()=>{if(!document.hidden)paintMemoryIndicator();});''', r'''  document.addEventListener('visibilitychange',()=>{if(document.hidden)clearNativeMemoryObservation();else paintMemoryIndicator();});
  window.addEventListener('storage',e=>{if(e.key==null||/auth|token|user/i.test(e.key||''))clearNativeMemoryObservation();});
  window.addEventListener('ds-android-tab-lifecycle-v1',e=>{if(e.detail?.foreground===false||e.detail?.appVisible===false)clearNativeMemoryObservation();});
  window.addEventListener('ds-qol-card-token-auth-captured-v1',()=>{if(!observedAccountScope)return;const scope=observedAccountScope;void Promise.resolve(window.DragonScriptQoL?.readObservedAccountScope?.()).then(v=>{if(observedAccountScope===scope&&v?.scope!==scope)clearNativeMemoryObservation();}).catch(()=>{if(observedAccountScope===scope)clearNativeMemoryObservation();});});'''),
        ];
        if (!replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed Android adapter anchors changed: native-memory-probe.js');
        }
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      if (const {'0134663631dfbb2ee5405486a3feaa18d7cdb97c','6d5672fb2b4230ee594d508094b5107a18f62609'}.contains(blob)) {
        const replacements = <(String, String)>[
          (r'''  host.replaceWith(memoryCard);''', r'''  // Android uses the foreground chat indicator, not desktop tab dispatch.
  manual.disabled=true;memoryStatus.hidden=true;
  memoryHelp.textContent='Android: enable the saved Memory count and refresh in the open chat. Automatic checks run only with the quality preference enabled, after normal replies in the foreground. Quality flags are estimates; saved Memory count is not model context usage.';
  host.replaceWith(memoryCard);'''),
        ];
        if (!replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed Android adapter anchors changed: native-memory-probe.js');
        }
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      return source;
    }

    if (file.endsWith('/favorite-bots.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (blob == 'c1f5059f6365df144af637047e4d3119be6cf5bd') {
        const replacements = <(String, String)>[
          (r'''if(DS.isNativeAndroidStorage?.()||!navigator.locks?.request||!DS.readObservedAccountScope)return null;''', r'''if(!navigator.locks?.request||!DS.readObservedAccountScope)return null;'''),
          (r"""if(navigator.locks?.request&&!DS.isNativeAndroidStorage?.())return navigator.locks.request('dsq-favorite-scan-journal-v1'""", r"""if(navigator.locks?.request)return navigator.locks.request('dsq-favorite-scan-journal-v1'"""),
          (r'''if(scanEnabled()&&!DS.isNativeAndroidStorage?.()&&navigator.locks?.request)''', r'''if(scanEnabled()&&navigator.locks?.request)'''),
        ];
        if (!replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed Android adapter anchors changed: favorite-bots.js');
        }
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      return source;
    }

    if (file.endsWith('/favorites-recovery.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'18a9c342628b49e2552124a5d17acce3bc98d826','aa68856a6d0cada14ad85819ace2ff45750a05ef','ca75a5c9a01c435e8f3ef7fc7c88399a751e62fa','70b7c376df850873aed85f93fcec95c79c4ac28d','6e085c6af0cf7d4e3f4cd556828dd63787505300','9ee772629e2ea42c1fe7b50d00ad85cb21d40c35','59307490bc854984d652470691cbb361c21df895'}.contains(blob)) {
        const replacements = <(String, String)>[
          (r'''  async function withNativeQueueLock(fn){
    if(!navigator.locks?.request)''', r'''  async function withNativeQueueLock(fn){
    if(DS.isNativeAndroidStorage?.())throw Error('Experimental bulk native collection assignment is unavailable on Android; use the native collection picker.');
    if(!navigator.locks?.request)'''),
        ];
        if (!replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed Android adapter anchors changed: content/favorites-recovery.js');
        }
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      return source;
    }

    if (file.endsWith('/generation-metadata-loader.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'0fc6eca842bae76da109554aa87040edca372251','84e0b1f96c163abec7b0dc7226293fd174faf87b','a0743e58cc2279265cc26d20d2f9f1e6bedd161b','992b2bacfcde429174b024bbb0d9ef0d074f19fc','63c397772f3a0d6d27813d73cbb01bd07ce0d546','b4063f3d9ea08a641bae331c9216d6b037bb74c1','605c676a0c63ae6d945f8cece9112f8a5e63db68','2e42301fb2466095f819a3d789d8f7e5634241fd','2ef2b576cd6dc4fa85850400f5aa2f887e24f461'}.contains(blob)) {
        const replacements = <(String, String)>[
          (r'''  window.addEventListener("ds-qol-android-generation-v1",e=>{try{const row=JSON.parse(e.detail); lifecycle?.activity("generation",row.id,row.phase);}catch{}});''', r'''  const androidGenPending=new Map(),androidGen={starts:0,ends:0,paired:0,unmatchedEnds:0,droppedStarts:0,totalMs:0,maxMs:0};
  window.__dsAndroidInspectorLiteGeneration=()=>({...androidGen,pending:androidGenPending.size});
  window.addEventListener("ds-qol-android-generation-v1",e=>{try{
    const row=JSON.parse(e.detail); lifecycle?.activity("generation",row.id,row.phase);
    if(window.__dsAndroidInspectorLiteEnabled!==true||!lifecycle?.managed||typeof row.id!=="string"||row.id.length!==36)return;
    if(row.phase==="start"){
      if(androidGenPending.has(row.id))return;
      androidGen.starts++;
      if(androidGenPending.size>=64){androidGen.droppedStarts++;return;}
      androidGenPending.set(row.id,performance.now());
    }else if(row.phase==="end"){
      androidGen.ends++;
      const start=androidGenPending.get(row.id);
      if(start===undefined){androidGen.unmatchedEnds++;return;}
      androidGenPending.delete(row.id);androidGen.paired++;
      const ms=Math.max(0,Math.round(performance.now()-start));androidGen.totalMs+=ms;androidGen.maxMs=Math.max(androidGen.maxMs,ms);
    }
  }catch{}});'''),
          (r'''    storageMeasurements.generationMetadataLiveCaptured=(storageMeasurements.generationMetadataLiveCaptured||0)+1;''', r'''    storageMeasurements.generationMetadataLiveCaptured=(storageMeasurements.generationMetadataLiveCaptured||0)+1;
    if(window.__dsAndroidInspectorLiteEnabled===true&&lifecycle?.managed){
      for(const [key,field] of [["inspectorLiteRequestedModel","requestedModel"],["inspectorLiteResponseEngine","responseEngine"],["inspectorLiteActualModel","actualModel"],["inspectorLiteServerModel","serverModel"]])if(row[field])storageMeasurements[key]=(storageMeasurements[key]||0)+1;
      if(Number.isFinite(row.elapsedMs)&&row.elapsedMs>=0){storageMeasurements.inspectorLiteElapsedSamples=(storageMeasurements.inspectorLiteElapsedSamples||0)+1;storageMeasurements.inspectorLiteElapsedTotalMs=(storageMeasurements.inspectorLiteElapsedTotalMs||0)+Math.round(row.elapsedMs);}
    }'''),
        ];
        if (!replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed generation diagnostic anchors changed');
        }
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      if (const {'0aaf1e41344e18fbdadb9241caeb6d0e0a26d0b2', '74ffd25f8dec379dca102591ae6c223a36a23367','ef236b123f9bbe0755ae8ea23ae6308debe54fb8', '06e14922a62cfb59cdd61693798131f267ed0cd3'}.contains(blob)) {
        if (source.split(r'''row.accountScope&&modelFields.some(k=>!!row[k])?reply.ledgerSaved===1:reply.retained===1''').length == 2) {
          source = source.replaceFirst(r'''row.accountScope&&modelFields.some(k=>!!row[k])?reply.ledgerSaved===1:reply.retained===1''', r'''row.accountScope&&modelFields.some(k=>!!row[k])&&!window.__spicyChatQolAndroidApp?reply.ledgerSaved===1:reply.retained===1''');
        }
      }
      if (const {'ef236b123f9bbe0755ae8ea23ae6308debe54fb8', '06e14922a62cfb59cdd61693798131f267ed0cd3'}.contains(blob)) {
        const oldAck = r'''result?.ok&&result.ledgerSaved===rows.length''';
        if (source.split(oldAck).length == 2) {
          source = source.replaceFirst(oldAck, r'''result?.ok&&(window.__spicyChatQolAndroidApp?result.retained===rows.length:result.ledgerSaved===rows.length)''');
          source = source.replaceFirst('QoL recovered saved generation evidence.', 'QoL recovered generation evidence into the retained Android cache.');
        }
      }
      return source;
    }
    if (file.endsWith('settings/feature-panels/personas.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'6327395faa8891e550bc31ca1d411b6f90914692','cbf62443298c9c80d5d9ae7a1d80dc2f86dcb0f1', '5392c9cf19b1edc2f2853bdfdfbd9ac269d007b2','b7f636776846c73e6a899b765d25eb17d4abb6ae'}.contains(blob)) {
        if (source.split(r'''account.replaceChildren(new Option('Persona text only',''));const store=await statsApi();''').length == 2) {
          source = source.replaceFirst(r'''account.replaceChildren(new Option('Persona text only',''));const store=await statsApi();''', r'''account.replaceChildren(new Option('Persona text only',''));if(typeof nativeAndroidOptionsStorage==='function'&&nativeAndroidOptionsStorage()){suggestionStatus.textContent+=' Android: desktop Your Stats history unavailable; use the local native history section when present.';return;}const store=await statsApi();''');
        }
      }
      return source;
    }
    // DS_ANDROID_037_STATS_GUARD: the desktop dashboard and its idle worker
    // are not available in Android. Do not change the synced preference.
    if (file.endsWith('/your-stats-native.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if(!const {'e4ad097d6c5e29df6a4c34a4509f218481e08f48','8c8ab41d71f1edec1f4d92d0f67a47f40dbc56d7','8c8e1ab57652ac1c5db074420990d011e76a2094','e7c131b47047ae7453292debad6342398fe8a51c','56fd8151a41ebac57b915f0f39ae48da76b902fd','06b758a9224b8a7e13c7d5131b20852c7b58b6e7'}.contains(blob)) return '// Your Stats dashboard is unavailable on Android.';
      const anchor = "    const idle=m.type==='DSQ_YOUR_STATS_IDLE_NATIVE';";
      if(source.split(anchor).length != 2) throw StateError('Reviewed native account reader changed');
      if (blob=='8c8ab41d71f1edec1f4d92d0f67a47f40dbc56d7'||blob=='8c8e1ab57652ac1c5db074420990d011e76a2094'||(blob=='e7c131b47047ae7453292debad6342398fe8a51c'||blob=='56fd8151a41ebac57b915f0f39ae48da76b902fd'||blob=='06b758a9224b8a7e13c7d5131b20852c7b58b6e7')) {
        const passiveGate = r"""&&cfg.mode!=='disabled'&&!['receiver','off'].includes(d.dsqScannerSyncConfigV1?.role)""";
        const roleGate = r"""&&cfg.mode!=='disabled'&&d.dsqScannerSyncConfigV1?.scope===cfg.key&&['producer','both','local'].includes(d.dsqScannerSyncConfigV1?.role)""";
        if (source.split(passiveGate).length != 2) {
          throw StateError('Reviewed passive Memory consent gate changed');
        }
        source = source.replaceFirst(passiveGate, roleGate);
        const memoryGate = r"""||cfg.mode==='disabled'||['receiver','off'].includes(values.dsqScannerSyncConfigV1?.role)""";
        const memoryRoleGate = r"""||cfg.mode==='disabled'||values.dsqScannerSyncConfigV1?.scope!==scope||!['producer','both','local'].includes(values.dsqScannerSyncConfigV1?.role)""";
        if (source.split(memoryGate).length != 2) {
          throw StateError('Reviewed Memory evidence gate changed');
        }
        source = source.replaceFirst(memoryGate, memoryRoleGate);
        const oldGate = "    if(cfg?.key!==scope||cfg.history!==true)return;";
        const newGate = r'''    if(cfg?.key!==scope||cfg.history!==true||cfg.mode==='disabled')return;
    const role=(await DS.storageGet(['dsqScannerSyncConfigV1'],{strict:true})).dsqScannerSyncConfigV1;
    if(role?.scope!==scope||!['producer','both','local'].includes(role.role))return;''';
        if ((blob=='e7c131b47047ae7453292debad6342398fe8a51c'||blob=='56fd8151a41ebac57b915f0f39ae48da76b902fd'||blob=='06b758a9224b8a7e13c7d5131b20852c7b58b6e7')) {
          const combinedGate = "    if(!(cfg?.key===scope&&cfg.history===true)&&config[manualKey]!==true&&!(rp?.enabled===true&&rp.history===true))return;";
          const combinedReplacement = r'''    const explicitHistory=config[manualKey]===true||(rp?.enabled===true&&rp.history===true);
    if(!explicitHistory){
      if(cfg?.key!==scope||cfg.history!==true||cfg.mode==='disabled')return;
      const role=(await DS.storageGet(['dsqScannerSyncConfigV1'],{strict:true})).dsqScannerSyncConfigV1;
      if(role?.scope!==scope||!['producer','both','local'].includes(role.role))return;
    }''';
          if (source.split(combinedGate).length != 2) {
            throw StateError('Reviewed combined history observation gate changed');
          }
          source=source.replaceFirst(combinedGate,combinedReplacement);
        } else {
          if (source.split(oldGate).length != 2) {
            throw StateError('Reviewed history observation gate changed');
          }
          source=source.replaceFirst(oldGate,newGate);
        }
      }
      final reader=source.replaceFirst(anchor, r'''    if(m.type!=='DSQ_YOUR_STATS_NATIVE'||!['ready','account'].includes(m.action))return false;
    const idle=false;''');
      const readerAnchor='  // Explicit local review account check; no new native transport.';
      if(reader.split(readerAnchor).length!=2) throw StateError('Reviewed native reader anchor changed');
      return reader.replaceFirst(readerAnchor, r'''
  DS.readAndroidVerifiedAccount=async()=>{
    if(!DS.isNativeAndroidStorage?.())return {ok:false};
    const read=()=>request({action:'account'});
    return navigator.locks?.request ? navigator.locks.request('dsq-research-export-v1',{mode:'shared',ifAvailable:true},lock=>lock?read():{ok:false,error:'Research export active'}) : read();
  };
  DS.readAndroidScanner=async(action,params)=>{
    if(!DS.isNativeAndroidStorage?.()||!['list','favoritePage','collections','collectionMembers','botMetadata','history'].includes(action))return {ok:false,error:'Unsupported scanner read'};
    const scope=params?.scope,accountId=params?.accountId;
    const data=await DS.storageGet(['dsqScannerSyncConfigV1','dsqIdleReadConfigV1'],{strict:true});
    const role=data.dsqScannerSyncConfigV1,config=data.dsqIdleReadConfigV1;
    if(!['producer','both','local'].includes(role?.role)||role.scope!==scope||config?.key!==scope||config.mode==='disabled'||(action==='history'&&config.history!==true)||(action==='botMetadata'&&config.metadata===false)||DS.canStartForegroundWork?.()===false||DS.state?.chatExportLock?.active||DS.chatAutomationWorkObserved?.()||DS.nativeGenerationActivityObserved?.())return {ok:false,error:'Scanner disabled or chat busy'};
    const id=await DS.readPersonaHistoryAccount({cachedOnly:true});
    if(id!==accountId||typeof id!=='string')return {ok:false,error:'Native account changed'};
    const canonical=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id)?id.toLowerCase():id;
    const derived=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode('dsq-your-stats-native-account-v1:'+canonical))),b=>b.toString(16).padStart(2,'0')).join('');
    if(derived!==scope||!navigator.locks?.request)return {ok:false,error:'Native account or scanner lock unavailable'};
    return navigator.locks.request('dsq-research-export-v1',{mode:'shared',ifAvailable:true},lock=>lock?request({action,accountId,botId:params.botId,conversationId:params.conversationId,cursor:params.cursor,collectionId:params.collectionId,idleRead:true}):{ok:false,error:'Research export active'});
  };
  // Explicit local review account check; no new native transport.
''');
    }
    if (file.endsWith('/sidebar.js')) {
      source = source.replaceFirst(
        'if(!nav||settings.enabled===false||!statsSidebarEnabled){existing?.remove();return;}',
        'if(true){existing?.remove();return;}',
      );
    }
    // DS_ANDROID_031_RELIABILITY_V1: block SCT runtime; keep Options readers
    // so synced desktop values are not silently reset by Android autosave.
    if (file.endsWith('/creator-tools-integration.js') &&
        !file.contains('/feature-panels/')) {
      return '// Creator Tools (SCT) is unavailable on Android.';
    }
    if (file.endsWith('/feature-panels/creator-tools-integration.js')) {
      // DS_ANDROID_034_SCT_GUARD: no connection UI, requests, or credentials.
      // Preserve the two shared preference readers without executing the panel.
      return r'''(() => {
        const host = document.getElementById('ds-feature-panel-creator-tools-integration');
        if (!host) return;
        const card = document.createElement('section');
        card.className = 'card';
        card.id = 'creatorToolsIntegrationCard';
        card.hidden = true;
        card.style.setProperty('display', 'none', 'important');
        const readers = window.__DSQ_FEATURE_SETTINGS_READERS__ ||= Object.create(null);
        const loaders = window.__DSQ_FEATURE_SETTINGS_LOADERS__ ||= Object.create(null);
        for (const key of ['creatorToolsIntegrationEnabled', 'creatorToolsDiagnostics']) {
          const el = document.createElement('input');
          el.type = 'checkbox';
          el.id = key;
          card.append(el);
          readers[key] = () => checked(key);
          loaders[key] = settings => setChecked(key, !!settings[key]);
        }
        host.replaceWith(card);
      })();''';
    }

    if (file.endsWith('/opened-chats.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n', '\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'e8ba59e702ad0fc30b17b7b6b9a10f96ccaab082','1198a5454b855741777030710e6ce2371b852c2b','3f18168a5c509a894002b8b78ff2497b10480d43','e16c9871a052c33d07128324e6f1e7ac20598d97'}.contains(blob)) {
        const replacements = <(String, String)>[
          (r'''  DS.isTemporarilyOpened=id=>''', r'''  window.__dsAndroidOpenedMembership=ids=>{tempMembership(ids);return true;};
  DS.isTemporarilyOpened=id=>'''),
          (r'''      if(changes[TEMP_OPENED_KEY])tempMembership(changes[TEMP_OPENED_KEY].newValue);''', r'''      // Android membership is native session state, not synced storage.
      if(changes[TEMP_OPENED_KEY]&&!window.__spicyChatQolAndroidApp)tempMembership(changes[TEMP_OPENED_KEY].newValue);'''),
        ];
        if (replacements.every((pair) => source.split(pair.$1).length == 2)) {
          for (final pair in replacements) { source = source.replaceFirst(pair.$1, pair.$2); }
        }
      }
      // .27 adds a separate desktop collection-organizer evidence writer.
      // Do not start that unreviewed local storage workflow on Android.
      if (const {'1198a5454b855741777030710e6ce2371b852c2b','3f18168a5c509a894002b8b78ff2497b10480d43','e16c9871a052c33d07128324e6f1e7ac20598d97'}.contains(blob)) {
        const anchor = '    window.__DSQ_ORGANIZER_READ_RECEIVE__=event=>{';
        if (source.split(anchor).length != 2) {
          throw StateError('Reviewed Android organizer evidence anchor changed');
        }
        source = source.replaceFirst(anchor,
            '$anchor\n      if(window.__spicyChatQolAndroidApp)return;');
      }
      return source;
    }

    if (file.endsWith('/core.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n', '\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'71133824b239afd126f49d7be9010e73c37f245a', 'ea896b5abc7e8bed8ba3b764de16a7eb57af38eb', '4422b4a47b6d806881fb68c9805a53547a72a39b', '8672100c0e683f6983cc3d90a4e6496660f9bcc8', 'b08d83c4bd3aeb487cbfa03e63fbe0b043ad2ace','16031ce4db04dc17b736e9bb32eba7718349ec77','678aadddc42b2305f50978140dd1c8328059f93d','1fe4df0ea9f41b6bbd06f5755eedcd71945a53da','5321d523c2c9f34f21f5ceddd0055caf34ac4d25','45b964e8ef6a3d7d2f3cedbd2abb71d465fd8885','f5b07202abe10784fb78d710e74bffae6a007106','f84e55a8293f463979079d62f5c4d487a5209e6a','98229ecd1c7c2e9c6006c6fd3c6fffffeb18011a','36515eca06a741d95a967a3aebfe166dcd690812','acc530171af0c09bfbdf92bd4d6378750dcb7f4b'}.contains(blob)) {
        if (const {'8672100c0e683f6983cc3d90a4e6496660f9bcc8', 'b08d83c4bd3aeb487cbfa03e63fbe0b043ad2ace','16031ce4db04dc17b736e9bb32eba7718349ec77','678aadddc42b2305f50978140dd1c8328059f93d','1fe4df0ea9f41b6bbd06f5755eedcd71945a53da','5321d523c2c9f34f21f5ceddd0055caf34ac4d25','45b964e8ef6a3d7d2f3cedbd2abb71d465fd8885','f5b07202abe10784fb78d710e74bffae6a007106','f84e55a8293f463979079d62f5c4d487a5209e6a','98229ecd1c7c2e9c6006c6fd3c6fffffeb18011a','36515eca06a741d95a967a3aebfe166dcd690812','acc530171af0c09bfbdf92bd4d6378750dcb7f4b'}.contains(blob)) {
          const strictRestoreAnchor = r'''    const result = await DS.storageGet(["settings", ...keys], {strict:true});
    requireCurrent(ownership);
    // storageGet rejects''';
          const legacyRestoreAnchor = r'''    const result = await DS.storageGet(["settings", ...keys]);
    requireCurrent(ownership);
    // storageGet rejects''';
          if (source.split(strictRestoreAnchor).length != 2) {
            throw StateError('Reviewed strict restoration anchor changed');
          }
          source = source.replaceFirst(strictRestoreAnchor, legacyRestoreAnchor);
        }
        const replacements = <(String, String)>[
          (r'''  DS.refreshAndroidSharedState = async function (dirtyKeys = []) {
    const ownership = DS.foregroundWorkToken();''', r'''  DS.refreshAndroidSharedState = async function (dirtyKeys = []) {
    const ownership = DS.foregroundWorkToken();
    const since = Number.isSafeInteger(DS.androidRestoreRevision) ? DS.androidRestoreRevision : null;
    const revision = await window.flutter_inappwebview.callHandler('androidStorageChangesSince',since);
    requireCurrent(ownership);
    if (revision?.ok!==true || !Number.isSafeInteger(revision.revision) || !Array.isArray(revision.keys)) throw Error('Native storage revision unavailable');
    const shared = new Set([DS.OPENED_KEY,DS.OPENED_META_KEY,DS.BLOCKED_BOTS_KEY,DS.PERSONAS_KEY,DS.NOT_INTERESTED_KEY,DS.FAVORITE_CREATORS_KEY,DS.FOLLOWED_CREATORS_KEY,DS.FAVORITE_BOTS_KEY,DS.LATER_BOTS_KEY,DS.BOT_ORGANIZER_KEY,DS.OOC_TEMPLATES_KEY,DS.LEGACY_PERSONAS_KEY,DS.CHAT_ORGANIZER_KEY,DS.RECENTLY_SEEN_BOTS_KEY,DS.CHARACTER_QOL_PROFILES_KEY].filter(Boolean));
    const dirty = new Set([...dirtyKeys,...revision.keys]);
    const full = revision.complete!==true;
    const settingsNeeded = full || [...dirty].some(key=>key==='settings'||key===DS.GRANULAR_SETTINGS_INDEX_KEY||key===DS.GRANULAR_SETTINGS_MIGRATION_KEY||DS.settingNameFromStorageKey(key));
    dirtyKeys = [...new Set([...dirty,...(full?shared:[])])].filter(key=>shared.has(key));'''),
          (r'''    const result = await DS.storageGet(["settings", ...keys]);
    requireCurrent(ownership);
    // storageGet rejects''', r'''    const requested = [...(settingsNeeded?["settings"]:[]),...keys];
    if (!requested.length) {
      DS.androidRestoreRevision=revision.revision;
      return {settingsChanged:false,sharedKeysChanged:false};
    }
    const result = await DS.storageGet(requested, {strict:true});
    const after = await window.flutter_inappwebview.callHandler('androidStorageChangesSince',revision.revision);
    requireCurrent(ownership);
    if(after?.ok!==true || after.revision!==revision.revision)throw Error('Native shared storage changed during restoration');
    // storageGet rejects'''),
          (r'''    if (!Object.hasOwn(result,"settings")) throw new Error("Shared settings missing; previous state retained");
    const changes = {};
    const nextSettings''', r'''    const changes = {};
    if(settingsNeeded){
    if (!Object.hasOwn(result,"settings")) throw new Error("Shared settings missing; previous state retained");
    const nextSettings'''),
          (r'''    // A missing projection is not proof of a list deletion.''', r'''    }
    // A missing projection is not proof of a list deletion.'''),
          (r'''      if (!Object.hasOwn(result,key) || result[key]==null) {
        if(key===DS.BLOCKED_BOTS_KEY''', r'''      if (!Object.hasOwn(result,key) || result[key]==null) {
        if(full && !dirty.has(key))continue; // never initialized; retain cache
        if(key===DS.BLOCKED_BOTS_KEY'''),
          (r'''    return {settingsChanged:!!changes.settings,sharedKeysChanged:keys.size>0};''', r'''    DS.androidRestoreRevision=revision.revision;
    return {settingsChanged:!!changes.settings,sharedKeysChanged:Object.keys(changes).some(key=>key!=="settings")};'''),
        ];
        if (const {'8672100c0e683f6983cc3d90a4e6496660f9bcc8', 'b08d83c4bd3aeb487cbfa03e63fbe0b043ad2ace','16031ce4db04dc17b736e9bb32eba7718349ec77','678aadddc42b2305f50978140dd1c8328059f93d','1fe4df0ea9f41b6bbd06f5755eedcd71945a53da','5321d523c2c9f34f21f5ceddd0055caf34ac4d25','45b964e8ef6a3d7d2f3cedbd2abb71d465fd8885','f5b07202abe10784fb78d710e74bffae6a007106','f84e55a8293f463979079d62f5c4d487a5209e6a','98229ecd1c7c2e9c6006c6fd3c6fffffeb18011a','36515eca06a741d95a967a3aebfe166dcd690812','acc530171af0c09bfbdf92bd4d6378750dcb7f4b'}.contains(blob) && !replacements.every((pair) => source.split(pair.$1).length == 2)) {
          throw StateError('Reviewed Android restoration anchors changed');
        }
        if (replacements.every((pair) => source.split(pair.$1).length == 2)) {
          for (final pair in replacements) { source = source.replaceFirst(pair.$1, pair.$2); }
          if (const {'4422b4a47b6d806881fb68c9805a53547a72a39b', '8672100c0e683f6983cc3d90a4e6496660f9bcc8', 'b08d83c4bd3aeb487cbfa03e63fbe0b043ad2ace','16031ce4db04dc17b736e9bb32eba7718349ec77','678aadddc42b2305f50978140dd1c8328059f93d','1fe4df0ea9f41b6bbd06f5755eedcd71945a53da','5321d523c2c9f34f21f5ceddd0055caf34ac4d25','45b964e8ef6a3d7d2f3cedbd2abb71d465fd8885','f5b07202abe10784fb78d710e74bffae6a007106','f84e55a8293f463979079d62f5c4d487a5209e6a','98229ecd1c7c2e9c6006c6fd3c6fffffeb18011a','36515eca06a741d95a967a3aebfe166dcd690812','acc530171af0c09bfbdf92bd4d6378750dcb7f4b'}.contains(blob)) {
            source += r'''
;(()=>{const DS=window.DragonScriptQoL;if(!DS?.state||window.__DSQ_TAB_GATE__?.paused)return;
  DS.readObservedAccountScope=async()=>{
    if(DS.canStartForegroundWork?.()===false||DS.isQolWorkerTab?.()||window.__DSQ_TAB_GATE__?.paused)return null;
    const ownership=DS.foregroundWorkToken?.(),path=location.pathname;
    if(document.documentElement?.getAttribute('data-ds-card-token-main-auth')!=='1')return null;
    return new Promise(resolve=>{
      const requestId=crypto.randomUUID(),type='ds-qol-observed-scope-result-v1';let timer;
      const finish=value=>{clearTimeout(timer);window.removeEventListener(type,on);resolve(value);};
      const on=e=>{try{const d=JSON.parse(e.detail);if(d.requestId!==requestId)return;if(path!==location.pathname||DS.foregroundWorkCurrent?.(ownership)===false||!/^[a-f0-9]{64}$/.test(d.scope||''))return finish(null);finish({scope:d.scope,importedScope:/^[a-f0-9]{64}$/.test(d.importedScope||'')?d.importedScope:null});}catch{}};
      timer=setTimeout(()=>finish(null),750);window.addEventListener(type,on);window.dispatchEvent(new CustomEvent('ds-qol-observed-scope-read-v1',{detail:requestId}));
    });
  };
})();
''';
          }
        }
      }
      if (const {'16031ce4db04dc17b736e9bb32eba7718349ec77','678aadddc42b2305f50978140dd1c8328059f93d','1fe4df0ea9f41b6bbd06f5755eedcd71945a53da','5321d523c2c9f34f21f5ceddd0055caf34ac4d25','45b964e8ef6a3d7d2f3cedbd2abb71d465fd8885','f5b07202abe10784fb78d710e74bffae6a007106','f84e55a8293f463979079d62f5c4d487a5209e6a','98229ecd1c7c2e9c6006c6fd3c6fffffeb18011a','36515eca06a741d95a967a3aebfe166dcd690812','acc530171af0c09bfbdf92bd4d6378750dcb7f4b'}.contains(blob)) {
        source = r'''          if (window.__spicyChatQolAndroidApp) {
            window.DSQNativeCapabilities = Object.freeze({schemaVersion:1,operations:Object.freeze({
              favoritesScanJournal:typeof navigator.locks?.request==='function',favoritesRecoverySearch:true,
              historicalModelLookup:true,durableModelEvidence:true,savedMemoryCount:true,savedMemoryQuality:true,
              personaAvatarFetch:true,renderedPersonaEditor:false,nativeCollectionRead:false,nativeCollectionWrite:false
            })});
          }
''' + source;
      }
      return source;
    }

    if (file.endsWith('/main.js')) {
      final bytes = utf8.encode(source.replaceAll('\r\n', '\n'));
      final blob = sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
      if (const {'44535e472ca58e60893e70756e0d5d90da0fe19b','49fb6e172ff015166dc9b6ee5e46e826b2a08a3a','c80488795db2dbb5d493db757fecadc47b325725','4dffccfc4039cca25ebc11413cb0e8b2e117c142','f6f011ff8b61c49d5364a4ad055a36bfeeba584b', '6931e8e9b55bdaa1d5bd455cd4b8a95e4314b38e', '69ada64286ed31337852b900b5244301b1382701','c652529b55ca39a26be2a0743407f8483c3cbd8e','95185b19bcf9a44af2bb7a041157c72a0c7c9e99','95870bd3928017b1d9b3de08ab7f1f7606a3ad91','d5bed8cb080519c1eddba1dc9d6fe700a0354690','50049045bd772efb6641bd1858b4f437933c182a','1d2aad81d67689511fcaf3f44906bcaeaa970835'}.contains(blob)) {
        const replacements = <(String, String)>[
          (r'''  function queueAndroidRestore() {''', r'''  window.__dsAndroidOpenedHistoryChanged=()=>{androidDirtyKeys.add(DS.OPENED_KEY);androidDirtyKeys.add(DS.OPENED_META_KEY);queueAndroidRestore();return true;};
  function queueAndroidRestore() {'''),
        ];
        if (replacements.every((pair) => source.split(pair.$1).length == 2)) {
          for (final pair in replacements) { source = source.replaceFirst(pair.$1, pair.$2); }
        }
        if (const {'4dffccfc4039cca25ebc11413cb0e8b2e117c142','f6f011ff8b61c49d5364a4ad055a36bfeeba584b', '6931e8e9b55bdaa1d5bd455cd4b8a95e4314b38e', '69ada64286ed31337852b900b5244301b1382701','c652529b55ca39a26be2a0743407f8483c3cbd8e','95185b19bcf9a44af2bb7a041157c72a0c7c9e99','95870bd3928017b1d9b3de08ab7f1f7606a3ad91','d5bed8cb080519c1eddba1dc9d6fe700a0354690','50049045bd772efb6641bd1858b4f437933c182a','1d2aad81d67689511fcaf3f44906bcaeaa970835'}.contains(blob)) {
          const oldAccount = r'''    if (!previous || !previous.foreground || !previous.appVisible || previous.handoff || reason==='account-change') {''';
          if (source.split(oldAccount).length == 2) {
            source = source.replaceFirst(oldAccount, r'''    if(reason==='account-change') DS.androidRestoreRevision=null;
    if (!previous || !previous.foreground || !previous.appVisible || previous.handoff || reason==='account-change') {''');
          }
        }
      }
      if (const {'69ada64286ed31337852b900b5244301b1382701','c652529b55ca39a26be2a0743407f8483c3cbd8e','95185b19bcf9a44af2bb7a041157c72a0c7c9e99','95870bd3928017b1d9b3de08ab7f1f7606a3ad91','d5bed8cb080519c1eddba1dc9d6fe700a0354690','50049045bd772efb6641bd1858b4f437933c182a','1d2aad81d67689511fcaf3f44906bcaeaa970835'}.contains(blob)) {
        const old = r'''if(favoriteMetadataOnly&&Object.keys(changes).length===1&&!settingsChanged&&typeof DS.applyStorageChanges==='function'){''';
        if (source.split(old).length != 2) {
          throw StateError('Reviewed Favorites refresh anchor changed');
        }
        source = source.replaceFirst(old, r'''if(!DS.isNativeAndroidStorage?.()&&favoriteMetadataOnly&&Object.keys(changes).length===1&&!settingsChanged&&typeof DS.applyStorageChanges==='function'){''');
      }
      return source;
    }

    // Reviewed chat-fill diagnostics are local counters, without Inspector.
    if (file.endsWith('/chat-list.js')) {
      const replacements = <(String, String)>[
        (r'''  let chatFillDiag = null;''', r'''  let chatFillDiag = null;
  // Android-only bounded counters; no Inspector, new requests or timers.
  const androidFill = {attempted:0, completed:0, interrupted:0, sessions:0, durationMs:0,
    lastVisible:null, lastLoaded:null};
  const addFill = (key, amount=1) => { androidFill[key] = Math.min(1000000000, androidFill[key]+amount); };
  window.__dsAndroidChatFillMetrics = () => ({...androidFill, inFlight:!!chatFillDiag?.page});'''),
        (r'''    if (!DS.isDiagnosticTraceActive?.('normal')) return;
    if (chatFillDiag''', r'''    if (!window.__spicyChatQolAndroidApp && !DS.isDiagnosticTraceActive?.('normal')) return;
    if (chatFillDiag'''),
        (r'''    chatFillDiag.attemptedPages++;''', r'''    chatFillDiag.attemptedPages++;
    addFill("attempted");'''),
        (r'''    const p = d.page; d.page = null;''', r'''    const p = d.page; d.page = null;
    addFill(outcome === 'completed' ? 'completed' : 'interrupted');
    addFill('durationMs', Math.min(3600000, Math.max(0, Date.now()-p.startedAt)));
    androidFill.lastVisible = Number.isSafeInteger(counts?.visible) ? Math.min(1000000, counts.visible) : null;
    androidFill.lastLoaded = Number.isSafeInteger(counts?.loaded) ? Math.min(1000000, counts.loaded) : null;'''),
        (r'''    chatFillDiag = null;
    try { DS.traceEvent''', r'''    chatFillDiag = null;
    addFill("sessions");
    try { DS.traceEvent'''),
      ];
      if (replacements.every((pair) => source.split(pair.$1).length == 2)) {
        for (final pair in replacements) {
          source = source.replaceFirst(pair.$1, pair.$2);
        }
      }
      return source;
    }

    // Android has a native saved-tab protection policy, not browser tabs.
    // The shared local preference panel is safe independently of desktop APIs.
    if (file.endsWith('/options-protected-conversations.js')) {
      const guard = '!globalThis.SpicyChatQoLPlatform?.detectEnvironment?.().capabilities?.realBrowserTabs';
      if (source.contains(guard)) {
        return source.replaceFirst(guard, '!window.__spicyChatQolAndroidApp');
      }
      return source;
    }

    // DS_ANDROID_V289_EXACT_COUNTS_NATIVE_BRIDGE: the existing MAIN-world
    // SpicyChat data bridge can supply counts. Android has no desktop worker
    // to query missing counts; do not schedule futile worker requests.
    if (file.endsWith('/exact-message-counts.js')) {
      const workerRequest =
          '    const response = await runtimeMessage({ type: "DS_EXACT_MESSAGE_COUNTS_FETCH", ids });';
      if (source.contains(workerRequest)) {
        return source.replaceFirst(workerRequest,
            '    // Android: use verified in-page counts; no desktop background lookup.\n'
            '    const response = { ok: true, counts: [], missing: ids };');
      }
      return source; // Future source shapes are not altered speculatively.
    }

    // DS_ANDROID_V145_287_CHAT_NUDGES_LOCAL: in-page Chat Nudge UI works on
    // Android, but its scheduled desktop background worker does not exist.
    if (file.endsWith('/chat-nudges.js')) {
      const desktopSync = 'chrome.runtime.sendMessage({ type: "DS_CHAT_NUDGE_SYNC" }, () => void chrome.runtime.lastError);';
      return source.replaceFirst(desktopSync,
          '/* Android: nudge state is stored locally; no background worker. */');
    }

    // These modules manage helper/browser tabs, or open another window as a
    // required part of the feature. Do not run them on Android at all.
    if (file.endsWith('/chat-lorebook-manager.js') ||
        file.endsWith('/auto-afk.js') ||
        file.endsWith('/list-fill.js') ||
        // DS_ANDROID_20261116_DESKTOP_RESEARCH_GUARD: no helper tabs or browser download verification.
        file.endsWith('/bulk-chat-research.js')) {
      return '// Desktop-only module omitted in Android single-WebView build.';
    }


    if (file.endsWith('/on-demand-modules.js')) {
      // The upstream source is verified before it is bundled or activated.
      const importAnchor = '    const promise = import(chrome.runtime.getURL(path)).then(() => {';
      // Rebuilt QoL 0.3.20 uses an asynchronous import inside its promise.
      final loaderBytes = utf8.encode(source.replaceAll('\r\n','\n'));
      final loaderBlob = sha1.convert([...utf8.encode('blob ${loaderBytes.length}\u0000'), ...loaderBytes]).toString();
      const currentImportAnchor = '      return import(chrome.runtime.getURL(path)).then(() => true);';
      const currentResolverAnchor = '      if (!globalThis.chrome?.runtime?.getURL) { failed.set(name,"Module URL resolver unavailable"); return false; }';
      final currentLoader = const {'48fce41aaa6ca788b9ae2f0369aeb5205c4a9b97', '9c83bb40a0be908cb2b4ef7094a5ff242b8e2ee8', '718280260ca099b7d08d5511013e02968c565bf3','7d7e76a8cf321e1217b8ead56eafb5babde33c6e','904f0138aad4285b05133553156d5d88edb9ac0f','752aa63f8caa139f10dc58bfda71c0a1fcdd5721','42e7c6349117622b093499eed787f1c49f11d109', 'f9e7f80cd7594023c58de33476f4a7cac82ca1db', 'fd08be7078c88ac6d977354b5aba313a25a408d1'}.contains(loaderBlob) &&
          source.split(currentImportAnchor).length == 2 && source.split(currentResolverAnchor).length == 2;
      const ensureAnchor = '  function ensure(name) {';
      const listAnchor = '    return list;';
      if ((!currentLoader && !source.contains(importAnchor)) ||
          !source.contains(ensureAnchor) ||
          !source.contains(listAnchor)) {
        // Fail closed for unknown upstream source shapes.
        return '// Android rejected an unsupported optional-module loader.';
      }
      // The APK never imports browser extension URLs. Retain the upstream
      // context-invalidated check and route/setting admission, but use the
      // existing native document-token queue for the actual optional load.
      if (currentLoader) {
        source = source.replaceFirst(currentResolverAnchor, '');
      }
      return source
          .replaceFirst(ensureAnchor, r''' 
  // DS_ANDROID_V145_NATIVE_MODULE_QUEUE: cap native bridge requests to two.
  // Every module still runs only if its route/setting asks for it.
  const pendingAndroidModules = [];
  let activeAndroidModules = 0;
  function pumpAndroidModules() {
    while (activeAndroidModules < 2 && pendingAndroidModules.length) {
      const job = pendingAndroidModules.shift();
      activeAndroidModules++;
      Promise.resolve().then(() => {
        if (DS.isQolPausedForTab?.()) throw Error("QoL tab is paused");
        if (!window.flutter_inappwebview?.callHandler) {
          throw Error("Android optional-module bridge unavailable");
        }
        return window.flutter_inappwebview.callHandler(
          "dsLoadOptionalQolModule", job.path,
          String(window.__spicyChatQolAndroidDocumentToken || "")
        );
      }).then(result => {
        if (result?.ok !== true) {
          throw Error(result?.error || "Android optional module failed");
        }
        job.resolve();
      }).catch(job.reject).finally(() => {
        activeAndroidModules--;
        pumpAndroidModules();
      });
    }
  }
  function androidLoadOptional(path) {
    return new Promise((resolve, reject) => {
      pendingAndroidModules.push({path, resolve, reject});
      pumpAndroidModules();
    });
  }
  function ensure(name) {
    // These require a desktop service worker, helper tabs or popup controls.
    if (window.__spicyChatQolAndroidApp && [
        "archive-community-themes", "chat-lorebook-manager",
        "creator-tools-integration"
    ].includes(name) || (window.__spicyChatQolAndroidApp && window.__dsAndroidUnavailableOptionalPaths?.includes(MODULES[name]))) return Promise.resolve(false);
''')
          .replaceFirst(currentLoader ? currentImportAnchor : importAnchor, currentLoader ? r'''      return androidLoadOptional(path).then(() => true);''' : r'''
    const operation = window.__spicyChatQolAndroidApp
      ? androidLoadOptional(path)
      : import(chrome.runtime.getURL(path));
    const promise = operation.then(() => {''')
          .replaceFirst(listAnchor,
              '    return list.filter(name => !["archive-community-themes", "chat-lorebook-manager", "creator-tools-integration"].includes(name) && !window.__dsAndroidUnavailableOptionalPaths?.includes(MODULES[name]));');
    }

    // QoL's common platform layer already hides the other desktop-only
    // controls. Supply the few missing 0.2.53 rules to BOTH downloaded and
    // bundled runtime scripts, and to Android's real Settings page.
    if (!file.endsWith('/platform-capabilities.js')) return source;

    const settingsAnchor = '    showQuickDislikeButtons: ["helperTabs"],';
    const settingsRules = '''
    showQuickLessLikeButtons: ["helperTabs"],
    showQuickNotInterestedButtons: ["helperTabs"],
    enableChatLorebookManager: ["helperTabs"],
    showBulkChatResearchExport: ["helperTabs", "backgroundWorkers"],
    archiveCommunityThemesEnabled: ["backgroundWorkers"],
    creatorToolsIntegrationEnabled: ["backgroundWorkers"],
    creatorToolsDiagnostics: ["backgroundWorkers"],''';
    const featureAnchor =
        '    "quick-dislike": { requires: ["helperTabs"], mode: "all" },';
    const featureRule =
        '    "chat-lorebook-manager": { requires: ["helperTabs"], mode: "all" },\n    "bulk-chat-research": { requires: ["helperTabs", "backgroundWorkers"], mode: "all" },\n    "archive-community-themes": { requires: ["backgroundWorkers"], mode: "all" },\n    "creator-tools-integration": { requires: ["backgroundWorkers"], mode: "all" },';
    const actionAnchor =
        '    bulkLessLikeBlockedBots: ["bulkOperations", "helperTabs"],';
    const actionRules = '''
    resumeBlockedLessLikeRun: ["bulkOperations", "helperTabs"],
    retryFailedBlockedLessLikes: ["bulkOperations", "helperTabs"],
    resetAndRedoBlockedLessLikes: ["bulkOperations", "helperTabs"],''';
    // If a future QoL changes its platform API, don't inject broken JS.
    // Existing shared desktop-only guards continue to apply.
    if (!source.contains(settingsAnchor) ||
        !source.contains(featureAnchor) ||
        !source.contains(actionAnchor)) {
      return source;
    }
    return source
        .replaceFirst(settingsAnchor, '$settingsAnchor$settingsRules')
        .replaceFirst(featureAnchor, '$featureAnchor\n$featureRule')
        .replaceFirst(actionAnchor, '$actionAnchor$actionRules');
  }

  static String _androidOptimizeComposerSource(String source) {
    // DS_ANDROID_V066_VERIFIED_RESULT: upstream now owns mobile composer width,
    // OOC lane and editor/keyboard gap fixes. Do not replace its updated editor
    // implementation with APK-era code; keep the older optimization for old QoL.
    if (source.contains('dsMobileComposerField')) {
      return source;
    }
    if (!source.contains('function resizeAndroidMessageEdit(textarea)')) {
      return source;
    }
    final resize = RegExp(
      r'  function resizeAndroidMessageEdit\(textarea\) \{[\s\S]*?(?=\n  function normalizeAndroidMessageEditors\(\))',
    );
    final normalize = RegExp(
      r'  function normalizeAndroidMessageEditors\(\) \{[\s\S]*?(?=\n  function scheduleAndroidMessageEditResize\(textarea = null\))',
    );
    final schedule = RegExp(
      r'  function scheduleAndroidMessageEditResize\(textarea = null\) \{[\s\S]*?(?=\n  function scheduleMobileSendWrapperNormalize\(\))',
    );
    if (resize.allMatches(source).length != 1 ||
        normalize.allMatches(source).length != 1 ||
        schedule.allMatches(source).length != 1) {
      return source;
    }

    return source
        .replaceFirst(resize, r'''  function resizeAndroidMessageEdit(textarea) {
    if (!androidAppRuntime() || !mobileLayoutActive()) return false;
    if (!textarea?.isConnected || !isMessageEditTextarea(textarea)) return false;

    const viewportHeight = Math.max(320,
      Number(window.visualViewport?.height || window.innerHeight || 640));
    const minHeight = 96;
    const maxHeight = Math.max(200, Math.min(360, viewportHeight * 0.46));
    const styleKey = `${minHeight}:${Math.round(maxHeight)}`;
    const styleChanged = textarea.dataset.dsAndroidEditStyleKey !== styleKey;

    // React's textarea autosizer and QoL must not write eight CSS properties
    // twice for every character. Apply the invariant style once per viewport.
    if (styleChanged) {
      const properties = {
        "min-height": `${minHeight}px`,
        "max-height": `${maxHeight}px`,
        "box-sizing": "border-box",
        "line-height": "1.5",
        "padding-top": "6px",
        "padding-bottom": "18px",
        "scroll-padding-bottom": "22px",
        "overscroll-behavior": "contain"
      };
      for (const [name, value] of Object.entries(properties)) {
        if (textarea.style.getPropertyValue(name) !== value ||
            textarea.style.getPropertyPriority(name) !== "important") {
          textarea.style.setProperty(name, value, "important");
        }
      }
      textarea.dataset.dsAndroidEditStyleKey = styleKey;
    }

    // When a user deletes text, drop the old measured height temporarily so
    // scrollHeight can shrink. Growing text uses just one measurement/layout.
    const currentLength = textarea.value.length;
    const previousLength = Number(textarea.dataset.dsAndroidEditPreviousLength || currentLength);
    if (currentLength < previousLength) {
      textarea.style.setProperty("height", "auto", "important");
    }
    textarea.dataset.dsAndroidEditPreviousLength = String(currentLength);
    const naturalHeight = Math.ceil(textarea.scrollHeight + 12);
    const wantedHeight = Math.max(minHeight, Math.min(maxHeight, naturalHeight));
    const capped = naturalHeight > maxHeight;
    const heightValue = `${wantedHeight}px`;
    const overflowValue = capped ? "auto" : "hidden";
    const heightChanged = textarea.style.getPropertyValue("height") !== heightValue ||
      textarea.style.getPropertyPriority("height") !== "important";
    if (heightChanged) textarea.style.setProperty("height", heightValue, "important");
    if (textarea.style.getPropertyValue("overflow-y") !== overflowValue) {
      textarea.style.setProperty("overflow-y", overflowValue, "important");
    }

    textarea.dataset.dsMobileMessageEditFixed = "1";
    const layoutReady = textarea.dataset.dsMobileMessageEditLayoutReady === "1";
    if (styleChanged || heightChanged || !layoutReady) {
      repairMessageEditAncestors(textarea, wantedHeight);
    }

    // Keep the active cursor visible without queuing an additional animation
    // frame every time the user types after hitting the height cap.
    if (!capped && textarea.scrollTop !== 0) textarea.scrollTop = 0;
    if (capped && document.activeElement === textarea) {
      const selectionEnd = Number(textarea.selectionEnd ?? textarea.value.length);
      if (selectionEnd >= textarea.value.length - 1) {
        const bottom = Math.max(0, textarea.scrollHeight - textarea.clientHeight);
        if (Math.abs(textarea.scrollTop - bottom) > 2) textarea.scrollTop = bottom;
      }
    }
    return true;
  }
''')
        .replaceFirst(normalize, r'''  function normalizeAndroidMessageEditors() {
    if (!androidAppRuntime() || !mobileLayoutActive()) return;
    // Reconcile restored layouts once when the active editor changes. Repeating
    // cleanup on every keyboard event is expensive on long message lists.
    const active = document.activeElement;
    const editor = active instanceof HTMLTextAreaElement && isMessageEditTextarea(active)
      ? active : (state.androidTrackedMessageEditor?.isConnected
        ? state.androidTrackedMessageEditor
        : document.querySelector("div[id^='message-'] textarea"));
    if (editor !== state.androidTrackedMessageEditor) {
      cleanupStaleMessageEditLayoutFixes();
      state.androidTrackedMessageEditor = editor || null;
    }
    if (editor && isMessageEditTextarea(editor)) resizeAndroidMessageEdit(editor);
  }
''')
        .replaceFirst(schedule, r'''  function scheduleAndroidMessageEditResize(textarea = null) {
    if (!androidAppRuntime() || !mobileLayoutActive()) return;
    cancelAnimationFrame(state.editResizeRaf);
    clearTimeout(state.editResizeTimer);

    state.editResizeRaf = requestAnimationFrame(() => {
      const active = document.activeElement;
      const editor = textarea?.isConnected && isMessageEditTextarea(textarea)
        ? textarea
        : (active instanceof HTMLTextAreaElement && isMessageEditTextarea(active)
          ? active : document.querySelector("div[id^='message-'] textarea"));
      if (!editor || !isMessageEditTextarea(editor)) return;
      resizeAndroidMessageEdit(editor);

      // One cheap conditional React-race check; no second full textarea scan,
      // no extra double-rAF, and no repeated ancestor restyling after typing.
      const expectedHeight = editor.style.getPropertyValue("height");
      state.editResizeTimer = setTimeout(() => {
        if (!editor.isConnected || !isMessageEditTextarea(editor)) return;
        if (editor.style.getPropertyValue("height") !== expectedHeight ||
            editor.dataset.dsMobileMessageEditLayoutReady !== "1") {
          resizeAndroidMessageEdit(editor);
        }
      }, 120);
    });
  }
''');
  }

  // A tiny event-driven diagnostic hook. No MutationObserver, interval or
  // chat-wide scan is installed. The app reads one snapshot *after* a renderer
  // freeze has ended, no more than once per two minutes.
  static const _androidChatPerformanceDiagnostic = r'''(() => {
  "use strict";
  if (window.__dsAndroidPerfDiagnosticInstalled) return;
  window.__dsAndroidPerfDiagnosticInstalled = true;
  // DS_ANDROID_PERF59_DIAGNOSTICS: passive, bounded long-task counters.
  // Observes only tasks >= 50ms; never reads message text or retains entries.
  const activity = { type: "none", at: 0 };
  const stamp = type => { activity.type = type; activity.at = Date.now(); };
  const tasks = { count: 0, worstMs: 0, totalMs: 0, recentMs: [] };
  try {
    if (typeof PerformanceObserver === "function" &&
        PerformanceObserver.supportedEntryTypes?.includes("longtask")) {
      const observer = new PerformanceObserver(list => {
        for (const item of list.getEntries()) {
          const duration = Math.round(Number(item.duration || 0));
          tasks.count++;
          tasks.totalMs += duration;
          tasks.worstMs = Math.max(tasks.worstMs, duration);
          tasks.recentMs.push(duration);
          if (tasks.recentMs.length > 12) tasks.recentMs.shift();
        }
      });
      observer.observe({ type: "longtask" });
    }
  } catch (_) { /* Unsupported Android System WebView: counters remain empty. */ }
  document.addEventListener("focusin", event => {
    const field = event.target;
    if (field instanceof HTMLTextAreaElement && field.closest("[id^='message-']")) {
      stamp("edit-focus");
    }
  }, true);
  document.addEventListener("click", event => {
    const button = event.target?.closest?.("button");
    if (!button) return;
    if (button.closest("#ds-long-chat-window-control")) {
      stamp("chat-history-control");
      return;
    }
    if (!button.closest("[id^='message-']")) return;
    const label = String(button.textContent || button.getAttribute("aria-label") || "")
      .trim().toLowerCase();
    if (label === "save" || label === "cancel") stamp(`edit-${label}`);
  }, true);
  window.__dsAndroidChatPerformanceSnapshot = () => {
    const DS = window.DragonScriptQoL;
    const state = DS?.state || {};
    const editor = document.querySelector("[id^='message-'] textarea");
    // QoL's runtime counter can be zero even when a full native chat is mounted.
    // Check the real DOM only on a requested recovery snapshot, never in a loop.
    const mountedMessages = document.querySelectorAll("div[id^='message-']").length;
    const reportedMessages = Number(state.runtimePerformance?.loadedChatMessages || 0);
    const heapBytes = Number(performance.memory?.usedJSHeapSize || 0);
    const runtime = state.runtimePerformance || {};
    return JSON.stringify({
      path: location.pathname,
      activity: activity.type,
      activityAgoMs: activity.at ? Date.now() - activity.at : null,
      activeEditor: !!editor,
      historyControl: !!document.getElementById("ds-long-chat-window-control"),
      folded: Number(state.performanceWindowHiddenCount || 0),
      shown: Number(state.performanceWindowVisibleCount || 0),
      loadedMessages: reportedMessages > 0 ? reportedMessages : mountedMessages,
      reportedLoadedMessages: reportedMessages,
      mountedMessages,
      messageCountSource: reportedMessages > 0 ? "qol-runtime" : "native-dom",
      documentElements: document.getElementsByTagName("*").length,
      heapUsedMiB: heapBytes > 0 ? Math.round(heapBytes / 1048576) : null,
      longTasks: { ...tasks, supported: tasks.count > 0 ||
        (typeof PerformanceObserver === "function" &&
         PerformanceObserver.supportedEntryTypes?.includes("longtask")) },
      injection: window.__dsAndroidQolInjectionMetrics || null,
      runtimeCounters: {
        nativeActionQuietDeferrals: Number(runtime.nativeActionQuietDeferrals || 0),
        swipeScans: Number(runtime.swipeScans || 0),
        swipeMessageRootsInspected: Number(runtime.swipeMessageRootsInspected || 0),
        slowPasses: Number(runtime.slowPasses || 0),
        // v0.2.61's shared monitor counts reuse instead of re-querying DOM.
        sharedLongTaskObserverReuses: Number(runtime.sharedLongTaskObserverReuses || 0),
        pressureDomSamples: Number(runtime.pressureDomSamples || 0),
        pressureDomSampleReuses: Number(runtime.pressureDomSampleReuses || 0),
        nativeSlowClickSamples: Number(runtime.nativeSlowClickSamples || 0),
        nativeWorstInputDelayMs: Number(runtime.nativeWorstInputDelayMs || 0)
      },
      pageHidden: document.hidden,
      performanceProfile: String(state.settings?.runtimePerformanceMode || "unknown")
    });
  };
})();''';
  // DS_ANDROID_TRANSFER_V063: overrides only the opt-in Transfer window on Android.
  // No native messages, chat text processing or work while the dialog is closed.
  static const _androidTransferMobileCss = r'''
@media (max-width: 760px) {
  html[data-spicychat-qol-android="1"] .ds-continuation-overlay {
    align-items: flex-start !important;
    overflow-y: auto !important;
    padding: 8px !important;
    padding-top: max(8px, env(safe-area-inset-top)) !important;
    padding-bottom: max(8px, env(safe-area-inset-bottom)) !important;
  }
  html[data-spicychat-qol-android="1"] .ds-continuation-panel {
    width: 100% !important;
    min-width: 0 !important;
    margin: 0 auto !important;
    max-height: calc(var(--ds-android-transfer-visible-height, 100dvh) - 16px) !important;
    overscroll-behavior: contain !important;
  }
  html[data-spicychat-qol-android="1"] .ds-continuation-fields {
    grid-template-columns: minmax(0, 1fr) !important;
  }
  html[data-spicychat-qol-android="1"] .ds-continuation-controls label {
    min-width: 0 !important;
  }
}
''';

  // Event-driven viewport fit. No polling, MutationObserver or history scan.
  static const _androidTransferViewportScript = r'''
(() => {
  "use strict";
  if (window.__dsAndroidTransferViewportInstalled) return;
  window.__dsAndroidTransferViewportInstalled = true;
  let scheduled = 0;
  const update = () => {
    scheduled = 0;
    const overlay = document.getElementById("ds-qol-continuation-overlay");
    if (!overlay || !window.matchMedia("(max-width: 760px)").matches) return;
    const viewport = window.visualViewport;
    if (!viewport) return;
    const height = Math.max(160, Math.round(viewport.height || innerHeight));
    const top = Math.max(0, Math.round(viewport.offsetTop || 0));
    overlay.style.setProperty("--ds-android-transfer-visible-height", `${height}px`);
    overlay.style.setProperty("height", `${height}px`, "important");
    overlay.style.setProperty("top", `${top}px`, "important");
    overlay.style.setProperty("bottom", "auto", "important");
  };
  const schedule = () => {
    if (scheduled) return;
    scheduled = requestAnimationFrame(update);
  };
  window.visualViewport?.addEventListener("resize", schedule, { passive: true });
  window.visualViewport?.addEventListener("scroll", schedule, { passive: true });
  document.addEventListener("focusin", event => {
    if (event.target?.closest?.(".ds-continuation-panel")) schedule();
  }, true);
  document.addEventListener("focusout", event => {
    if (event.target?.closest?.(".ds-continuation-panel")) schedule();
  }, true);
})();
''';

  // DS_ANDROID_V064_VERIFIED_TEXT_DOWNLOAD: one Android-specific download path.
  static const _androidV064ImportMobileCss = r'''
@media (max-width: 760px) {
  html[data-spicychat-qol-android="1"] #ds-qol-lorebook-import-confirm {
    align-items: flex-start !important;
    overflow-y: auto !important;
    padding: 8px !important;
    padding-top: max(8px, env(safe-area-inset-top)) !important;
    padding-bottom: max(8px, env(safe-area-inset-bottom)) !important;
  }
  html[data-spicychat-qol-android="1"] #ds-qol-lorebook-import-confirm > [role="dialog"] {
    box-sizing: border-box !important;
    width: 100% !important;
    min-width: 0 !important;
    max-height: calc(100dvh - 16px) !important;
    overflow-y: auto !important;
    padding: 12px !important;
  }
}
''';

  // Installed AFTER shared QoL modules: leaves desktop code and Android settings alone.
  static const _androidV064VerifiedTextDownloadScript = r'''
(() => {
  "use strict";
  if (window.__dsAndroidV064VerifiedTextDownloadInstalled) return;
  if (!window.__spicyChatQolAndroidApp ||
      !window.flutter_inappwebview?.callHandler) return;
  const DS = window.DragonScriptQoL;
  if (!DS || typeof DS.downloadTextFile !== "function") return;
  window.__dsAndroidV064VerifiedTextDownloadInstalled = true;
  // The shared saver currently launches native export without awaiting it.
  // Safety-backup callers must wait until Android confirms the actual bytes.
  DS.downloadTextFile = async function androidVerifiedDownloadTextFile(
    text, filename = "spicychat-qol-export.txt",
    mimeType = "text/plain;charset=utf-8"
  ) {
    const value = String(text ?? "");
    if (!value) return { ok: false, error: "Export payload is empty." };
    const safeName = String(filename || "spicychat-qol-export.txt")
      .replace(/[\\/:*?"<>|]+/g, "-")
      .replace(/^\.+|\.+$/g, "")
      .slice(0, 180) || "spicychat-qol-export.txt";
    const safeMime = String(mimeType || "text/plain;charset=utf-8").slice(0, 120);
    try {
      // Text is sent ONCE: no duplicate content property, no retries after timeout.
      const raw = await window.flutter_inappwebview.callHandler(
        "saveFile", JSON.stringify({
          filename: safeName,
          mimeType: safeMime,
          text: value
        })
      );
      let result = raw;
      if (typeof raw === "string") {
        try { result = JSON.parse(raw); } catch {}
      }
      const expectedBytes = new Blob([value]).size;
      if (expectedBytes > 0 && result?.ok === true && result?.verified === true &&
          Number(result?.bytes) === expectedBytes) {
        return { ok: true, method: "android-verified", verified: true,
          bytes: expectedBytes, bytesWritten: expectedBytes,
          savedBytes: expectedBytes, fileSize: expectedBytes };
      }
      return { ok: false, canceled: result?.canceled === true,
        error: String(result?.error || (result?.canceled ? "Save canceled" :
          "Android did not verify the saved file")) };
    } catch (error) {
      return { ok: false, error: String(error?.message || error ||
        "Android save failed") };
    }
  };
})();
''';


  // DS_ANDROID_V067_MEMORY_PACK_MOBILE: shared QoL owns Memory Packs logic.
  // Only mobile viewport/keyboard layout is adjusted by Android.
  static const _androidV067MemoryPackMobileCss = r'''
@media (max-width: 760px), (pointer: coarse) {
  html[data-spicychat-qol-android="1"] .ds-memory-pack-screen {
    align-items: start !important;
    overflow-y: auto !important;
    padding: 8px !important;
    padding-top: max(8px, env(safe-area-inset-top)) !important;
    padding-bottom: max(8px, env(safe-area-inset-bottom)) !important;
    height: var(--ds-android-memory-pack-visible-height, 100dvh) !important;
    box-sizing: border-box !important;
  }
  html[data-spicychat-qol-android="1"] .ds-memory-pack-panel {
    box-sizing: border-box !important;
    width: 100% !important;
    min-width: 0 !important;
    max-height: calc(var(--ds-android-memory-pack-visible-height, 100dvh) - 16px) !important;
    padding: 10px !important;
    overflow-y: auto !important;
    overscroll-behavior: contain !important;
  }
  html[data-spicychat-qol-android="1"] .ds-memory-pack-fields,
  html[data-spicychat-qol-android="1"] .ds-memory-pack-card {
    grid-template-columns: minmax(0, 1fr) !important;
  }
  html[data-spicychat-qol-android="1"] .ds-memory-pack-panel :is(input,textarea,select) {
    box-sizing: border-box !important;
    min-width: 0 !important;
    max-width: 100% !important;
  }
}
''';

  // No polling or MutationObserver. Closed windows trigger no measurements.
  static const _androidV067MemoryPackViewportScript = r'''
(() => {
  "use strict";
  if (window.__dsAndroidV067MemoryPackViewportInstalled) return;
  window.__dsAndroidV067MemoryPackViewportInstalled = true;
  let scheduled = false;
  const update = () => {
    scheduled = false;
    const screen = document.getElementById("ds-memory-pack-screen");
    if (!screen || !window.visualViewport ||
        !window.matchMedia("(max-width: 760px), (pointer: coarse)").matches) return;
    const vp = window.visualViewport;
    const height = Math.max(160, Math.round(vp.height || innerHeight));
    const top = Math.max(0, Math.round(vp.offsetTop || 0));
    screen.style.setProperty("--ds-android-memory-pack-visible-height", `${height}px`);
    screen.style.setProperty("top", `${top}px`, "important");
    screen.style.setProperty("bottom", "auto", "important");
  };
  const schedule = () => {
    if (!document.getElementById("ds-memory-pack-screen") || scheduled) return;
    scheduled = true;
    requestAnimationFrame(update);
  };
  window.visualViewport?.addEventListener("resize", schedule, { passive: true });
  window.visualViewport?.addEventListener("scroll", schedule, { passive: true });
  document.addEventListener("focusin", event => {
    if (event.target?.closest?.(".ds-memory-pack-panel")) schedule();
  }, true);
  document.addEventListener("focusout", event => {
    if (event.target?.closest?.(".ds-memory-pack-panel")) schedule();
  }, true);
})();
''';

  Future<void> loadAssets() async {
    if (!runtimeEnabled) return;
    final loadClock = Stopwatch()..start();
    final cssClock = Stopwatch()..start();
    final remoteActive = qolUpdates.hasDownloadedBundle;

    // Load *all* styles in extension-manifest order. Since v0.2.44 QoL
    // ships additional CSS modules (Explorer, Memory Vault, Chat Index, etc.)
    // and content.css on its own cannot style those interfaces completely.
    // This covers both downloaded QoL updates and APK-bundled fallback files.
    final cssChunks = <String>[];
    if (remoteActive) {
      final paths = qolUpdates.runtimeCssPaths;
      if (paths.isEmpty) {
        throw StateError('Downloaded QoL bundle has no stylesheets.');
      }
      // DS_ANDROID_V144_ORDERED_ASSET_IO: up to eight file reads at
      // once, but append in manifest order. This reduces startup IO latency
      // without increasing peak memory to all scripts at once.
      for (var offset = 0; offset < paths.length; offset += 8) {
        final batch = paths.skip(offset).take(8).toList(growable: false);
        final sources = await Future.wait<String?>(
          batch.map(qolUpdates.readDownloadedText),
        );
        for (var i = 0; i < batch.length; i++) {
          final relative = batch[i];
          final source = sources[i];
          if (source == null) {
            throw StateError('Downloaded QoL stylesheet missing: $relative');
          }
          cssChunks.add(source);
        }
      }
    } else {
      for (var offset = 0; offset < _bundledCssFiles.length; offset += 8) {
        final batch = _bundledCssFiles.skip(offset).take(8).toList(growable: false);
        cssChunks.addAll(await Future.wait<String>(batch.map(rootBundle.loadString)));
      }
    }
    // Only activate Android Transfer adjustments if shared QoL actually
    // contains the published Transfer stylesheet (remote or synced APK fallback).
    final hasChatContinuation = remoteActive
        ? qolUpdates.runtimeCssPaths.any((p) => p.endsWith('/chat-continuation.css'))
        : _bundledCssFiles.any((p) => p.endsWith('/chat-continuation.css'));
    if (hasChatContinuation) cssChunks.add(_androidTransferMobileCss);
    cssChunks.add(_androidV064ImportMobileCss);
    final hasMemoryPacks = remoteActive
        ? qolUpdates.runtimeJsPaths.any((p) => p.endsWith('/memory-packs.js'))
        : _bundledJsFiles.any((p) => p.endsWith('/memory-packs.js'));
    if (hasMemoryPacks) cssChunks.add(_androidV067MemoryPackMobileCss);
    _cssContent = cssChunks.join('\n\n');
    final cssReadMs = cssClock.elapsedMilliseconds;
    final earlyClock = Stopwatch()..start();

    _extensionVersion = remoteActive && qolUpdates.activeVersion.isNotEmpty
        ? qolUpdates.activeVersion
        : bundledExtensionVersion;

    // Install the SAME shared MAIN-world bridge at document start so the
    // first native /users/settings response can be observed on /favorite-bots.
    // Other shared modules still load normally, in manifest order, on load.
    final earlyMainSource = remoteActive
        ? await qolUpdates.readDownloadedText('content/card-token-main.js')
        : await rootBundle.loadString('assets/js/card-token-main.js');
    if (earlyMainSource == null || earlyMainSource.isEmpty) {
      throw StateError('Verified QoL bundle is missing card-token-main.js');
    }
    _earlyCardTokenMainScript = '''(() => {
  if (location.protocol !== 'https:' ||
      !['spicychat.ai', 'www.spicychat.ai'].includes(location.hostname)) return;
$earlyMainSource
})();''';

    final earlyReadMs = earlyClock.elapsedMilliseconds;
    final runtimeClock = Stopwatch()..start();
    final bridge = await rootBundle.loadString('assets/js/bridge.js');
    final buffer = StringBuffer()
      ..writeln('// SpicyChat QOL Android bundled injection')
      ..writeln('// Shared QoL source may be overlaid by the in-app updater.')
      ..writeln(
        'window.__spicyChatQolBundledVersion = ${jsonEncode(_extensionVersion)}; window.__dsAndroidInspectorLiteEnabled = ${const bool.fromEnvironment('DS_ANDROID_INSPECTOR_LITE', defaultValue: true)};',
      )
      ..writeln('window.__dsAndroidUnavailableOptionalPaths = ${jsonEncode(qolUpdates.androidSkippedOptionalPaths)};')
      ..writeln('// === Android native bridge (APK-owned) ===')
      ..writeln(bridge)
      ..writeln();

    // DS_ANDROID_V057_BINARY_RESOURCE_FIX: expose ONLY the signed/hashed QoL Archive cover image to
    // chrome.runtime.getURL() as an in-memory data URI. Do not expose local
    // filesystem paths or general-purpose file/resource URLs to a web page.
    List<int>? archiveCover;
    if (remoteActive) {
      archiveCover = await qolUpdates.readDownloadedImage(
        'icons/qol-archive-cover.png',
      );
    }
    if (archiveCover == null) {
      try {
        final embedded = await rootBundle.load(
          'assets/options/qol-archive-cover.png',
        );
        archiveCover = embedded.buffer.asUint8List(
          embedded.offsetInBytes, embedded.lengthInBytes,
        );
      } catch (_) {
        // Older APKs do not contain this optional resource.
      }
    }
    if (archiveCover != null && archiveCover.length >= 1000 &&
        archiveCover.length <= 2 * 1024 * 1024 &&
        archiveCover[0] == 0x89 && archiveCover[1] == 0x50 &&
        archiveCover[2] == 0x4e && archiveCover[3] == 0x47) {
      final dataUrl = 'data:image/png;base64,${base64Encode(archiveCover)}';
      buffer.writeln(
        'window.__dsAndroidQolArchiveCoverUrl = ${jsonEncode(dataUrl)};',
      );
    }

    // Android does not have chrome-extension:// web-accessible-resource URLs.
    // Install the two MAIN-world network bridges directly before the normal
    // extension loaders run. The APK-owned runtime guard below makes those
    // loaders treat the already-installed bridge as successfully loaded, so
    // they still send their normal enabled/disabled control state without
    // making broken page-relative /content/*.js requests.
    for (final relative in _androidMainWorldBridgeFiles) {
      String? source;
      if (remoteActive) {
        source = await qolUpdates.readDownloadedText(relative);
      }
      source ??= await rootBundle.loadString(
        'assets/js/${_baseName(relative)}',
      );
      buffer
        ..writeln('// === Android MAIN-world bridge $relative ===')
        ..writeln(source)
        ..writeln();
    }

    // APK-owned compatibility/touch guard. Keep this inline so the normal
    // extension-to-Android sync cannot delete it as an unlisted JS asset.
    buffer
      ..writeln('// === Android runtime fixes (APK-owned) ===')
      ..writeln(r'''(() => {
  "use strict";

  if (window.__dsQolAndroidRuntimeFixesInstalled) return;
  window.__dsQolAndroidRuntimeFixesInstalled = true;

  // -------------------------------------------------------------------------
  // Android MAIN-world bridge loader compatibility
  // -------------------------------------------------------------------------
  //
  // The normal browser extension loads these files through chrome-extension://
  // web-accessible-resource URLs. Android injects the bridge source directly
  // before the shared extension bundle instead. When the normal loader later
  // appends its <script src="content/...-bridge.js">, treat that exact request
  // as already loaded so its normal load callback still sends control state.
  // This avoids page-relative /chat/.../content/*.js requests and MIME errors.

  const preinstalledBridgeMarkers = new Map([
    ["generation-metadata-bridge.js", "__DSQ_GENERATION_METADATA_BRIDGE__"],
    ["exact-message-counts-bridge.js", "__DSQ_EXACT_MESSAGE_COUNTS_BRIDGE__"]
  ]);

  const nativeAppendChild = Node.prototype.appendChild;
  Node.prototype.appendChild = function dsAndroidAppendChild(child) {
    if (child instanceof HTMLScriptElement) {
      const raw = String(child.getAttribute("src") || child.src || "");
      let name = "";
      try {
        name = new URL(raw, location.href).pathname.split("/").pop() || "";
      } catch {
        name = raw.split(/[/?#]/).filter(Boolean).pop() || "";
      }

      const marker = preinstalledBridgeMarkers.get(name.toLowerCase());
      if (marker && window[marker]) {
        queueMicrotask(() => {
          try {
            child.dispatchEvent(new Event("load"));
          } catch {}
        });
        return child;
      }
    }

    return nativeAppendChild.call(this, child);
  };

  // -------------------------------------------------------------------------
  // Touch tooltip / hold timing
  // -------------------------------------------------------------------------
  //
  // Android WebView can leave a CSS/React hover state active after a normal
  // tap. On Like/Favorite controls that makes tooltips such as "Unlike" appear
  // even though the user never deliberately held the button. Convert touch
  // tooltips into a real hold gesture: short taps stay tooltip-free; a tooltip
  // may become visible only after a deliberate hold.

  const TOOLTIP_HOLD_MS = 850;
  const TOOLTIP_MOVE_CANCEL_PX = 16;
  const TOOLTIP_SUPPRESS_CLASS = "ds-android-touch-tooltip-suppress";
  const TOOLTIP_STYLE_ID = "ds-android-touch-tooltip-guard-style";

  let tooltipTouch = null;
  let tooltipTimer = 0;

  function ensureTooltipStyle() {
    if (document.getElementById(TOOLTIP_STYLE_ID)) return;

    const style = document.createElement("style");
    style.id = TOOLTIP_STYLE_ID;
    style.textContent = `
      html.${TOOLTIP_SUPPRESS_CLASS} [role="tooltip"],
      html.${TOOLTIP_SUPPRESS_CLASS} [data-radix-tooltip-content],
      html.${TOOLTIP_SUPPRESS_CLASS} [data-slot="tooltip-content"],
      html.${TOOLTIP_SUPPRESS_CLASS} .react-aria-Tooltip,
      html.${TOOLTIP_SUPPRESS_CLASS} [class*="tooltip" i] {
        opacity: 0 !important;
        visibility: hidden !important;
        pointer-events: none !important;
      }

      html.${TOOLTIP_SUPPRESS_CLASS} [data-tooltip-content]::before,
      html.${TOOLTIP_SUPPRESS_CLASS} [data-tooltip-content]::after {
        content: none !important;
        opacity: 0 !important;
        visibility: hidden !important;
        pointer-events: none !important;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  function suppressTouchTooltips() {
    ensureTooltipStyle();
    document.documentElement?.classList.add(TOOLTIP_SUPPRESS_CLASS);
  }

  function allowTouchTooltips() {
    document.documentElement?.classList.remove(TOOLTIP_SUPPRESS_CLASS);
  }

  function tooltipHostFromTarget(target) {
    if (!(target instanceof Element)) return null;

    const interactive = target.closest(
      "button, a, [role='button'], input, select, textarea"
    );
    if (!interactive) return null;

    return interactive.closest?.("[data-tooltip-content]") ||
      target.closest?.("[data-tooltip-content]") ||
      null;
  }

  function clearTooltipTimer() {
    if (tooltipTimer) {
      clearTimeout(tooltipTimer);
      tooltipTimer = 0;
    }
  }

  function cancelTooltipHold(pointerId = null) {
    if (
      tooltipTouch &&
      pointerId != null &&
      tooltipTouch.pointerId !== pointerId
    ) {
      return;
    }

    clearTooltipTimer();
    tooltipTouch = null;
    suppressTouchTooltips();
  }

  ensureTooltipStyle();

  document.addEventListener("pointerdown", event => {
    if (event.pointerType && !["touch", "pen"].includes(event.pointerType)) {
      return;
    }

    const host = tooltipHostFromTarget(event.target);
    if (!host) return;

    clearTooltipTimer();
    suppressTouchTooltips();

    tooltipTouch = {
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      host,
      held: false
    };

    tooltipTimer = window.setTimeout(() => {
      if (!tooltipTouch || tooltipTouch.pointerId !== event.pointerId) return;
      tooltipTouch.held = true;
      tooltipTimer = 0;
      allowTouchTooltips();
    }, TOOLTIP_HOLD_MS);
  }, true);

  document.addEventListener("pointermove", event => {
    if (!tooltipTouch || tooltipTouch.pointerId !== event.pointerId) return;

    const dx = event.clientX - tooltipTouch.startX;
    const dy = event.clientY - tooltipTouch.startY;
    if (Math.hypot(dx, dy) > TOOLTIP_MOVE_CANCEL_PX) {
      cancelTooltipHold(event.pointerId);
    }
  }, true);

  document.addEventListener("pointerup", event => {
    if (!tooltipTouch || tooltipTouch.pointerId !== event.pointerId) return;

    const wasHeld = tooltipTouch.held;
    clearTooltipTimer();
    tooltipTouch = null;

    // Keep the short-tap state suppressed so Android's sticky touch-hover cannot
    // make the tooltip appear a moment after the finger has already lifted.
    if (wasHeld) {
      setTimeout(suppressTouchTooltips, 160);
    } else {
      suppressTouchTooltips();
    }
  }, true);

  document.addEventListener("pointercancel", event => {
    cancelTooltipHold(event.pointerId);
  }, true);

  document.addEventListener("contextmenu", event => {
    if (!tooltipTouch || tooltipTouch.held) return;
    if (!tooltipHostFromTarget(event.target)) return;

    event.preventDefault();
    event.stopPropagation();
  }, true);

  console.log(
    `[DS Android] runtime fixes ready; touch tooltip hold=${TOOLTIP_HOLD_MS}ms`
  );
})();''')
      ..writeln()
      ..writeln('// === Android diagnostic hook (APK-owned) ===')
      ..writeln(_androidChatPerformanceDiagnostic)
      ..writeln();

    if (remoteActive) {
      final paths = qolUpdates.runtimeJsPaths;
      for (var offset = 0; offset < paths.length; offset += 8) {
        final batch = paths.skip(offset).take(8).toList(growable: false);
        final sources = await Future.wait<String?>(
          batch.map(qolUpdates.readDownloadedText),
        );
        for (var i = 0; i < batch.length; i++) {
          final relative = batch[i];
          final source = sources[i];
          if (source == null) {
            throw StateError(
              'Active QoL update is missing runtime file: $relative',
            );
          }
          final optimized = _androidDesktopOnlySource(
            relative,
            relative.endsWith('/composer-control.js')
                ? _androidOptimizeComposerSource(source)
                : source,
          );
          buffer
            ..writeln('// === downloaded $relative ===')
            ..writeln(optimized)
            ..writeln();
        }
      }
    } else {
      for (var offset = 0; offset < _bundledJsFiles.length; offset += 8) {
        final batch = _bundledJsFiles.skip(offset).take(8).toList(growable: false);
        final sources = await Future.wait<String>(batch.map(rootBundle.loadString));
        for (var i = 0; i < batch.length; i++) {
          final path = batch[i];
          final source = sources[i];
          final optimized = _androidDesktopOnlySource(
            path,
            path.endsWith('/composer-control.js')
                ? _androidOptimizeComposerSource(source)
                : source,
          );
          buffer
            ..writeln('// === $path ===')
            ..writeln(optimized)
            ..writeln();
        }
      }
    }

    // The shared Transfer module remains unchanged. This only adjusts
    // its mobile viewport while the on-screen keyboard is visible.
    if (hasChatContinuation) {
      buffer
        ..writeln('// === Android Transfer viewport (APK-owned) ===')
        ..writeln(_androidTransferViewportScript)
        ..writeln();
    }
    buffer
      ..writeln()
      ..writeln('// === Android verified text downloads (v0.2.64) ===')
      ..writeln(_androidV064VerifiedTextDownloadScript);
    if (hasMemoryPacks) {
      buffer
        ..writeln()
        ..writeln('// === Android Memory Packs viewport (v0.2.67) ===')
        ..writeln(_androidV067MemoryPackViewportScript);
    }
    _jsBundle = buffer.toString();
    final runtimeReadMs = runtimeClock.elapsedMilliseconds;
    _runtimeUsesDownloadedAssets = remoteActive;
    _runtimeAssetSha = remoteActive ? qolUpdates.activeSha : '';
    // Options is a separate surface. Avoid assembling and retaining its
    // multi-megabyte HTML during every ordinary application startup.
    releaseOptionsAssets();
    const optionsReadMs = 0;
    _lastAssetLoadTiming = 'source=${remoteActive ? "downloaded" : "APK"}; '
        'cssReadMs=$cssReadMs; earlyAssetReadMs=$earlyReadMs; '
        'runtimeReadAndAssemblyMs=$runtimeReadMs; '
        'optionsReadMs=$optionsReadMs; totalLoadMs=${loadClock.elapsedMilliseconds}';
    notifyListeners();
  }

  Future<void> reloadAfterQolUpdate() => loadAssets();

  Future<void> ensureOptionsAssets() async {
    if (!runtimeEnabled) throw StateError('QoL is disabled');
    final inFlight = _optionsLoad;
    if (inFlight != null) return inFlight;
    if (_optionsHtml.isNotEmpty) return;
    final remote = _runtimeUsesDownloadedAssets;
    final sha = _runtimeAssetSha;
    bool current() => remote == _runtimeUsesDownloadedAssets &&
        sha == _runtimeAssetSha && (!remote || (qolUpdates.hasDownloadedBundle && qolUpdates.activeSha == sha));
    if (!current()) throw StateError('QoL bundle changed; retry Options');
    final task = _loadOptions(remoteActive: remote);
    _optionsLoad = task;
    try {
      await task;
      if (!current()) throw StateError('QoL bundle changed; retry Options');
    } catch (_) {
      releaseOptionsAssets();
      rethrow;
    } finally {
      _optionsLoad = null;
    }
  }

  void releaseOptionsAssets() {
    _optionsHtml = '';
    _optionsSupportText.clear();
  }

  Future<void> _loadOptions({required bool remoteActive}) async {
    Future<String?> loadOptional(
      String remotePath,
      String bundledPath,
    ) async {
      if (remoteActive) {
        final remote = await qolUpdates.readDownloadedText(remotePath);
        if (remote != null) return remote;
        // A complete downloaded bundle is mandatory. Never silently
        // combine missing modular Settings files with stale APK assets.
        throw StateError('Downloaded QoL Options file missing: $remotePath');
      }

      try {
        return await rootBundle.loadString(bundledPath);
      } catch (_) {
        return null;
      }
    }

    final htmlSource = await loadOptional(
      'options.html',
      'assets/options/options.html',
    );
    if (htmlSource == null || htmlSource.trim().isEmpty) {
      throw StateError('Android Options HTML is unavailable.');
    }

    var html = htmlSource.replaceFirst(
      'Keep specific saved conversations safe from QoL tab cleanup, discarding and closing. Manual browser tab closing still works.',
      'Protect saved conversations from automatic Android tab cleanup and ordinary retained-tab sleeping. Manual close/sleep and emergency memory eviction remain possible. The saved-tab limit may be exceeded to preserve protected conversations.',
    );
    // Browser-store reminders are not applicable to the Android APK.
    if (html.contains('id="communityFeedbackCard"')) {
      html = html.replaceFirst('</head>', '<style>#communityFeedbackReminder,#communityFeedbackAutomatic,#communityFeedbackReset,#communityFeedbackOpen,#communityFeedbackStatus,[data-community-rate],[data-community-rate-copy],label:has(#communityFeedbackAutomatic){display:none!important}</style></head>');
      html = html.replaceFirst('Community &amp; Feedback</h2>', 'Community &amp; Feedback</h2><p class="hint">Android: browser-extension review reminders are unavailable. Community and survey links remain available.</p>');
    }
    // A desktop extension page cannot run in the Android options WebView.
    // Replace only its links, leaving unrelated options and settings intact.
    html = html.replaceAll(
      '<a href="your-stats.html" target="_blank" rel="noopener">Your Stats — account activity, history and statistics</a>',
      '<span>Your Stats — unavailable in the Android app</span>',
    ).replaceAll(
      '<a class="button-link" href="your-stats.html#idle" target="_blank" rel="noopener">Account-verified Favorites backup and idle scanning</a>',
      '<span>Account-verified Favorites backup and idle scanning — desktop only</span>',
    );

    // v0.2.92: Creator Backups moved from an eager options.html script tag to
    // a JS-created deferred script. Android Settings is an inlined HTML page,
    // with no working settings/ URL on the WebView origin. Embed this single
    // verified support file before options.js when it is absent from HTML.
    // The desktop loader detects the registered functions and never fetches it.
    final creatorBackupTag = RegExp(
      r'''<script\b[^>]*\bsrc=["']settings/features/options-creator-backups\.js["']''',
      caseSensitive: false,
    );
    if (!creatorBackupTag.hasMatch(html) &&
        html.contains('settings/options-lazy-tab-cleanup.js')) {
      final source = await loadOptional(
        'settings/features/options-creator-backups.js',
        'assets/options/options-creator-backups.js',
      );
      if (source == null || source.trim().isEmpty) {
        throw StateError('Android Creator Backup Settings dependency missing.');
      }
      const marker = '<script src="options.js"></script>';
      if (!html.contains(marker)) {
        throw StateError('Android Options entry script is missing.');
      }
      html = html.replaceFirst(
        marker,
        '<script data-ds-options-source="settings/features/options-creator-backups.js">'
        '${_safeScript(source)}</script>\n$marker',
      );
    }

    if (!html.contains('name="viewport"')) {
      html = html.replaceFirst(
        RegExp(
          r'''(<meta\s+charset=["'][^"']+["']\s*/?>)''',
          caseSensitive: false,
        ),
        r'''$1
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">''',
      );
    }

    final bundledBaseCss = await loadOptional(
      'options.css',
      'assets/options/options.css',
    );
    const mobileMarker = '/* Android WebView / phone layout */';
    String mobileCss = '';
    if (bundledBaseCss != null) {
      final markerAt = bundledBaseCss.indexOf(mobileMarker);
      if (markerAt >= 0) {
        mobileCss = bundledBaseCss.substring(markerAt);
      }
    }

    final stylesheetRegex = RegExp(
      r'''<link\b[^>]*\bhref=["']([^"']+\.css(?:[?#][^"']*)?)["'][^>]*>''',
      caseSensitive: false,
    );

    final stylesheetMatches =
        stylesheetRegex.allMatches(html).toList().reversed.toList();

    for (final match in stylesheetMatches) {
      final rawPath = match.group(1) ?? '';
      final relative = _cleanLocalOptionPath(rawPath);
      if (relative == null) continue;

      var css = await loadOptional(
        relative,
        'assets/options/${_baseName(relative)}',
      );

      if (css == null) {
        if (_baseName(relative).toLowerCase() == 'options.css') {
          throw StateError('Required Android Options stylesheet is missing.');
        }
        html = html.replaceRange(match.start, match.end, '');
        continue;
      }

      if (_baseName(relative).toLowerCase() == 'options.css' &&
          mobileCss.isNotEmpty &&
          !css.contains(mobileMarker)) {
        css = '$css\n\n$mobileCss';
      }

      html = html.replaceRange(
        match.start,
        match.end,
        '<style data-ds-options-source="${_htmlAttr(relative)}">'
        '${_safeStyle(css)}</style>',
      );
    }

    final androidBridge =
        '${await rootBundle.loadString("assets/options/options-bridge.js")}\n'
        '${await rootBundle.loadString("assets/native/options-lazy.js")}';
    String gitBlob(String value) {
      final bytes = utf8.encode(value.replaceAll('\r\n','\n'));
      return sha1.convert([...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();
    }
    final optionAdapters = <String,(String,String)>{
      'settings/options-section-navigation.js': _extensionVersion == '0.3.22'
          ? ('d8f4b2bdb283bc6bc7fa1cc8c0142128c738ed3f','options-nav-collections.js')
          : AndroidCompatibilityRegistry.settingsNavigationCurrent.contains(_extensionVersion)
          ? ('6580fec52e587d3767b1c071fa6df6e31caf31a6','options-nav-current.js')
          : (AndroidCompatibilityRegistry.settingsNavigation.contains(_extensionVersion) ? '4f448451a4d90cee2b85ad5a4bdecb041d89999b' : '7cc6bfc680ae39d1e30b3a2cdac608bf68ea0c05','options-nav.js'),
      'settings/options-lazy-tab-cleanup.js':('3d0c674ae80256e09e15d3f2d03014db8819867a','options-lazy-tools.js'),
      'settings/options-account-sync.js':('c24e767513457408d100e304d5f214f25c4e4618','options-sync-timing.js'),
      'settings/features/options-saved-bot-managers.js': const {'0.3.22','0.3.23','0.3.24','0.3.25','0.3.26'}.contains(_extensionVersion)
          ? ('e99229d4f6f1809b6c01310446e756e48a2128bf','options-managers-collections.js')
          : ('4fcdcfe31dc97547ebe4ea58f1c0acc7240a4ced','options-managers.js'),
    };
    var lazySupported = false;
    if (AndroidCompatibilityRegistry.lazySettings.contains(_extensionVersion)) {
      final nav = await loadOptional('settings/options-section-navigation.js','assets/options/options-section-navigation.js');
      final tools = await loadOptional('settings/options-lazy-tab-cleanup.js','assets/options/options-lazy-tab-cleanup.js');
      lazySupported = nav != null && tools != null && gitBlob(nav) == optionAdapters['settings/options-section-navigation.js']!.$1 && gitBlob(tools) == '3d0c674ae80256e09e15d3f2d03014db8819867a';
    }


    final scriptRegex = RegExp(
      r'''<script\b[^>]*\bsrc=["']([^"']+\.js(?:[?#][^"']*)?)["'][^>]*>\s*</script>''',
      caseSensitive: false,
    );

    // The modular Settings controller runs before options.js in QoL 0.2.47.
    // Install Android's chrome/storage shim before the FIRST script.
    final runtimeMatches = scriptRegex.allMatches(html).where((match) =>
        _baseName(match.group(1) ?? '').toLowerCase() != 'options-bridge.js').toList();
    final firstRuntimeScriptStart = runtimeMatches.isEmpty ? null : runtimeMatches.first.start;
    final scriptMatches =
        scriptRegex.allMatches(html).toList();
    final assembled = StringBuffer();
    var cursor = 0;

    for (final match in scriptMatches) {
      final rawPath = match.group(1) ?? '';
      final relative = _cleanLocalOptionPath(rawPath);
      assembled.write(html.substring(cursor, match.start));
      cursor = match.end;
      if (relative == null) {
        assembled.write(match.group(0));
        continue;
      }

      final name = _baseName(relative).toLowerCase();

      if (name == 'options-bridge.js') {
        continue;
      }

      var source = await loadOptional(
        relative,
        'assets/options/${_baseName(relative)}',
      );

      if (source == null) {
        if (name == 'options.js' || name == 'feature-registry.js') {
          throw StateError(
            'Required Android Options script is missing: $relative',
          );
        }
        continue;
      }

      source = _androidDesktopOnlySource(relative, source);
      if (name == 'options.js') {
        source = _androidCompatOptionsScript(source);
      }
      final adapter = optionAdapters[relative];
      if (AndroidCompatibilityRegistry.lazySettings.contains(_extensionVersion) && adapter != null && gitBlob(source) == adapter.$1) {
        source = await rootBundle.loadString('assets/native/${adapter.$2}');
      }


      final prefix = match.start == firstRuntimeScriptStart
          ? '<script>${_safeScript(androidBridge)}</script>\n'
          : '';
      final lazyType = RegExp(r'''\btype=["'](application/x-dsq-lazy-feature-panel|application/x-ds-lazy)["']''').firstMatch(match.group(0) ?? '')?.group(1);
      if (lazySupported && lazyType != null) {
        // The src is an inert owner path, not a network request. Local bytes
        // are loaded by the reviewed on-demand Settings loader on first use.
        assembled.write('$prefix<script type="$lazyType" src="${_htmlAttr(relative)}" data-ds-options-lazy>'
            '${_safeScript(source)}</script>');
        continue;
      }

      final suffix = name == 'options.js'
          ? '\n<script>${_safeScript(_androidOptionsRecoveryScript())}</script>'
          : '';

      assembled.write(
        '$prefix'
        '<script data-ds-options-source="${_htmlAttr(relative)}">'
        '${_safeScript(source)}</script>'
        '$suffix',
      );
    }

    assembled.write(html.substring(cursor));
    html = assembled.toString();
    _optionsHtml = html;

    _optionsSupportText.clear();
    for (final name in const ['CHANGELOG.md', 'CHANGELOG-LEGACY.md', 'features.md']) {
      if (name == 'CHANGELOG-LEGACY.md' && !AndroidCompatibilityRegistry.legacyChangelog.contains(_extensionVersion)) continue;
      final text = await loadOptional(name, 'assets/options/$name');
      if (text != null) {
        _optionsSupportText[name] = text;
      }
    }
  }

  /// The desktop Options script historically ran a long list of setup helpers
  /// directly at top-level. One browser-only helper throwing in Android WebView
  /// therefore prevented setupTabs() and load() from ever running, leaving the
  /// page stuck on "Version loading..." and showing uninitialized defaults.
  ///
  /// Guard only that startup block for Android. The shared extension source is
  /// left untouched and each helper still runs in its original order.
  String _androidCompatOptionsScript(String source) {
    const blockStartMarker = '\nreorderOptionsUi();\n';
    const blockEndMarker = 'setupControlCenterControls();\n';

    final startMarkerAt = source.indexOf(blockStartMarker);
    if (startMarkerAt >= 0) {
      final blockStart = startMarkerAt + 1;
      final endCallAt = source.indexOf(blockEndMarker, blockStart);
      if (endCallAt >= 0) {
        final blockEnd = endCallAt + blockEndMarker.length;
        final originalBlock = source.substring(blockStart, blockEnd);
        final guarded = <String>[];

        for (final rawLine in originalBlock.split('\n')) {
          final line = rawLine.trim();
          if (line.isEmpty) continue;
          guarded.add(
            'try { $line } catch (error) { '
            'console.error("[DS Android Options] startup helper failed", '
            '${jsonEncode(line)}, error); '
            '(window.__dsAndroidOptionsBootErrors ||= []).push({'
            'step: ${jsonEncode(line)}, error: String(error?.stack || error)'
            '}); }',
          );
        }

        source = source.replaceRange(
          blockStart,
          blockEnd,
          '${guarded.join('\n')}\n',
        );
      }
    }

    const modernBootBlock = '\nsetupTabs();\nsetupSettingsAutosave();\nload();\n';
    const legacyBootBlock = '\nsetupTabs();\nload();\n';
    final bootBlock = source.contains(modernBootBlock) ? modernBootBlock : legacyBootBlock;
    if (source.contains(bootBlock)) {
      source = source.replaceFirst(
        bootBlock,
        '''
try {
  setupTabs();
} catch (error) {
  console.error("[DS Android Options] setupTabs failed", error);
  (window.__dsAndroidOptionsBootErrors ||= []).push({
    step: "setupTabs()",
    error: String(error?.stack || error)
  });
}
try {
  if (typeof setupSettingsAutosave === "function") setupSettingsAutosave();
} catch (error) {
  console.error("[DS Android Options] settings autosave initialization failed", error);
  (window.__dsAndroidOptionsBootErrors ||= []).push({
    step: "setupSettingsAutosave()",
    error: String(error?.stack || error)
  });
}
window.__dsAndroidOptionsLoadStarted = true;
Promise.resolve()
  .then(() => load())
  .catch(error => {
    window.__dsAndroidOptionsLoadError = String(error?.stack || error);
    console.error("[DS Android Options] load failed", error);
  });
''',
      );
    }

    return source;
  }

  /// Final APK-owned safety net. If an unexpected future extension change
  /// aborts options.js before its normal boot block, run the two core boot
  /// functions from a separate script and always replace the placeholder
  /// version text with the active shared-QoL version.
  ///
  /// It also owns one bounded Android-only Changelog fallback. The extension
  /// still gets first chance to render CHANGELOG.md normally; if the Options
  /// WebView is still stuck on "Loading changelog...", Android reads the same
  /// active/bundled text through the native handler and renders a simple,
  /// readable fallback instead of leaving the page loading forever.
  String _androidOptionsRecoveryScript() {
    final version = jsonEncode(_extensionVersion);
    return '''
(() => {
  const activeVersion = $version;

  const applyVersionFallback = () => {
    const node = document.getElementById("versionText");
    if (!node) return;
    const text = String(node.textContent || "");
    if (!text.trim() || /version\\s+loading/i.test(text)) {
      node.textContent = "v" + activeVersion;
    }
  };

  const changelogStillLoading = host => {
    if (!host || host.dataset.loaded === "1") return false;
    const text = String(host.textContent || "").trim();
    return !text || /loading\\s+changelog/i.test(text);
  };

  const waitForFlutterBridge = (timeoutMs = 1800) => new Promise(resolve => {
    const started = Date.now();
    const poll = () => {
      if (window.flutter_inappwebview?.callHandler) {
        resolve(window.flutter_inappwebview);
        return;
      }
      if (Date.now() - started >= timeoutMs) {
        resolve(null);
        return;
      }
      setTimeout(poll, 50);
    };
    poll();
  });

  const renderChangelogFallback = text => {
    const host = document.getElementById("changelogContent");
    if (!changelogStillLoading(host)) return true;

    const source = String(text || "").trim();
    if (!source) return false;

    host.replaceChildren();
    host.dataset.loaded = "1";
    host.dataset.dsAndroidFallback = "1";

    const blocks = source
      .split(/\\n(?=##\\s+)/g)
      .map(block => block.trim())
      .filter(Boolean);

    for (const block of blocks) {
      const lines = block.split(/\\r?\\n/);
      const headingLine = String(lines.shift() || "").trim();
      const card = document.createElement("section");
      card.className = "card ds-android-changelog-fallback-card";
      card.style.cssText =
        "padding:12px 14px;margin:10px 0;border-radius:10px;" +
        "background:rgba(255,255,255,.035);" +
        "border:1px solid rgba(255,255,255,.08);";

      const heading = document.createElement("h3");
      heading.textContent = headingLine.replace(/^#+\\s*/, "") || "Changelog";
      heading.style.cssText = "margin:0 0 8px;font-size:16px;";
      card.appendChild(heading);

      let list = null;
      const flushList = () => {
        if (!list) return;
        card.appendChild(list);
        list = null;
      };

      for (const rawLine of lines) {
        const line = String(rawLine || "").trim();
        if (!line) {
          flushList();
          continue;
        }

        if (/^-\\s+/.test(line)) {
          list ??= document.createElement("ul");
          list.style.cssText = "margin:6px 0 0;padding-left:20px;";
          const item = document.createElement("li");
          item.textContent = line.replace(/^-\\s+/, "");
          item.style.cssText = "margin:4px 0;line-height:1.45;";
          list.appendChild(item);
          continue;
        }

        flushList();
        const paragraph = document.createElement("p");
        paragraph.textContent = line.replace(/^#+\\s*/, "");
        paragraph.style.cssText = "margin:6px 0;line-height:1.45;";
        card.appendChild(paragraph);
      }

      flushList();
      host.appendChild(card);
    }

    return host.childElementCount > 0;
  };

  const recoverChangelog = async () => {
    const host = document.getElementById("changelogContent");
    if (!changelogStillLoading(host)) return;

    const bridge = await waitForFlutterBridge();
    if (!bridge?.callHandler) {
      if (changelogStillLoading(host)) {
        host.textContent = "Could not load changelog.";
        host.dataset.dsAndroidFallback = "error";
      }
      return;
    }

    let text = null;
    try {
      text = await Promise.race([
        bridge.callHandler("optionsReadBundledText", "CHANGELOG.md"),
        new Promise(resolve => setTimeout(() => resolve(null), 2200))
      ]);
    } catch (error) {
      console.warn("[DS Android Options] Changelog fallback read failed", error);
    }

    if (!renderChangelogFallback(text) && changelogStillLoading(host)) {
      host.textContent = "Could not load changelog.";
      host.dataset.dsAndroidFallback = "error";
    }
  };

  queueMicrotask(async () => {
    if (!window.__dsAndroidOptionsLoadStarted) {
      try {
        if (typeof setupTabs === "function") setupTabs();
      } catch (error) {
        console.error("[DS Android Options] recovery setupTabs failed", error);
      }

      try {
        if (typeof load === "function") {
          window.__dsAndroidOptionsLoadStarted = true;
          await load();
        }
      } catch (error) {
        window.__dsAndroidOptionsLoadError = String(error?.stack || error);
        console.error("[DS Android Options] recovery load failed", error);
      }
    }

    applyVersionFallback();
  });

  setTimeout(applyVersionFallback, 500);
  setTimeout(applyVersionFallback, 1500);

  // Let the extension's own loadChangelog() win when it works. Only take over
  // after a bounded delay if Android is still showing the placeholder.
  setTimeout(() => { void recoverChangelog(); }, 1400);
})();
''';
  }

  String? _cleanLocalOptionPath(String source) {
    final raw = source.trim();
    if (raw.isEmpty) return null;

    final lower = raw.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('//') ||
        lower.startsWith('data:') ||
        lower.startsWith('blob:')) {
      return null;
    }

    final clean = raw.split(RegExp(r'[?#]')).first.trim();
    if (clean.isEmpty ||
        clean.startsWith('/') ||
        clean.contains('../') ||
        clean == '..') {
      return null;
    }

    return clean.replaceAll('\\', '/');
  }

  String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final at = normalized.lastIndexOf('/');
    return at < 0 ? normalized : normalized.substring(at + 1);
  }

  String _htmlAttr(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  String _safeScript(String value) =>
      value.replaceAll(RegExp(r'</script', caseSensitive: false), r'<\/script');

  String _safeStyle(String value) =>
      value.replaceAll(RegExp(r'</style', caseSensitive: false), r'<\/style');

  String? optionsSupportText(String name) => _optionsSupportText[name];

  String get cssInjectionScript {
    final escaped = _cssContent
        .replaceAll('\\', '\\\\')
        .replaceAll("'", "\\'")
        .replaceAll('\n', '\\n')
        .replaceAll('\r', '');

    return '''
      (function() {
        var style = document.getElementById('ds-qol-injected-css');
        if (!style) {
          style = document.createElement('style');
          style.id = 'ds-qol-injected-css';
          document.head.appendChild(style);
        }
        style.textContent = '$escaped';
      })();
    ''';
  }
}
