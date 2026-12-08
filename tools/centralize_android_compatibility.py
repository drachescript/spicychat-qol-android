#!/usr/bin/env python3
"""Generate exact-policy-preserving runtime refactor in a disposable checkout."""
import argparse,re,subprocess,json
from pathlib import Path
PIN='ff81e177077eda8a4d1ffb7a479a9b6e74475fe7'
ROOT='android_app/lib/'
def version_set(first,last=19):
    return '{'+', '.join("'0.3."+str(i)+"'" for i in range(first,last+1))+'}'
def main():
    p=argparse.ArgumentParser();p.add_argument('--repo',type=Path,required=True);a=p.parse_args();root=a.repo
    def git(*args):return subprocess.check_output(['git','-C',str(root),*args],text=True).strip()
    if git('rev-parse','HEAD')!=PIN or git('status','--porcelain','--untracked-files=no'):raise ValueError('Clean exact production baseline required')
    groups={'privateStorage':(3,19),'multiWebView':(9,19),'retainedStorage':(10,19),'openedLifecycle':(13,19),'localFeatures':(14,19),'reportLinks':(15,19),'reportSettings':(15,19),'legacyChangelog':(16,19),'lazySettings':(17,19),'settingsNavigation':(18,19),'exportCheckpoint':(3,5),'exportImageLinks':(6,8),'exportGroupSpeakers':(9,9),'exportForeground':(10,13),'exportRulebook':(14,16),'exportCurrent':(17,19)}
    plan={
      'screens/adaptive_webview_host.dart':[('openedLifecycle',1),('multiWebView',1)],
      'screens/options_screen.dart':[('reportSettings',1)],
      'screens/webview_screen.dart':[('retainedStorage',2),('openedLifecycle',2),('localFeatures',1),('reportLinks',1)],
      'services/qol_update_service.dart':[('legacyChangelog',2)],
    }
    output={}; count=0
    for path,rows in plan.items():
        text=(root/ROOT/path).read_text()
        for name,n in rows:
            anchor='const '+version_set(*groups[name])
            if text.count(anchor)!=n:raise ValueError(f'Unexpected gate {path} {name}')
            text=text.replace(anchor,'AndroidCompatibilityRegistry.'+name);count+=n
        output[path]=text
    path='services/android_private_storage.dart';text=(root/ROOT/path).read_text()
    anchor='<String>'+version_set(*groups['privateStorage'])
    if text.count(anchor)!=1:raise ValueError('Unexpected private storage gate')
    output[path]=text.replace(anchor,'AndroidCompatibilityRegistry.privateStorage');count+=1
    path='services/js_bundle_service.dart';text=(root/ROOT/path).read_text()
    # Export and lazy Settings share a version set today but are independent contracts.
    start=text.index("if (relative == 'content/chat-export.js'");end=text.index('return _androidDesktopOnlySource(relative, source);',start)
    block=text[start:end]
    for name in ['exportCheckpoint','exportImageLinks','exportForeground','exportRulebook','exportCurrent']:
        anchor='const '+version_set(*groups[name])
        if block.count(anchor)!=1:raise ValueError('Unexpected export gate '+name)
        block=block.replace(anchor,'AndroidCompatibilityRegistry.'+name);count+=1
    anchor="_extensionVersion == '0.3.9'"
    if block.count(anchor)!=1:raise ValueError('Unexpected group speakers gate')
    block=block.replace(anchor,'AndroidCompatibilityRegistry.exportGroupSpeakers.contains(_extensionVersion)');count+=1
    text=text[:start]+block+text[end:]
    for name,n in [('lazySettings',2),('settingsNavigation',1)]:
        anchor='const '+version_set(*groups[name])
        if text.count(anchor)!=n:raise ValueError('Unexpected Settings gate '+name)
        text=text.replace(anchor,'AndroidCompatibilityRegistry.'+name);count+=n
    output[path]=text
    for path,text in output.items():
        if path=='screens/adaptive_webview_host.dart':continue # part of webview_screen.dart
        prefix='../services/' if path.startswith('screens/') else ''
        output[path]="import '"+prefix+"android_compatibility_registry.dart';\n"+text
    decl='// Exact reviewed sets; no semver ranges or implicit future admission.\nclass AndroidCompatibilityRegistry {\n'
    for name,limits in groups.items():decl+='  static const '+name+' = <String>'+version_set(*limits)+';\n'
    decl+='}\n'
    output['services/android_compatibility_registry.dart']=decl
    test="import 'package:flutter_test/flutter_test.dart';\nimport 'package:spicychat_qol_app/services/android_compatibility_registry.dart';\nvoid main() {\n  test('exact legacy admission parity and unknown versions rejected', () {\n"
    for name,(first,last) in groups.items():
        test+=f"    expect(AndroidCompatibilityRegistry.{name}, equals(<String>{version_set(first,last)}));\n"
        test+=f"    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) {{ expect(AndroidCompatibilityRegistry.{name}.contains(v), isFalse); }}\n"
    test+='  });\n}\n'
    for path,text in output.items():(root/ROOT/path).write_text(text)
    (root/'android_app/test/android_compatibility_registry_test.dart').write_text(test)
    print(json.dumps({'baseline':PIN,'centralizedGates':count,'featureSets':len(groups),'changedFiles':list(output),'admissionExpanded':False,'publicationAllowed':False},indent=2))
if __name__=='__main__':main()
