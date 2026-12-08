#!/usr/bin/env python3
"""Read-only compatibility evidence. Never registers hashes, authorizes native calls or publishes."""
import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REGISTRY = json.loads((ROOT / 'tools/android_compatibility_contracts.json').read_text())

def git(repo, *args):
    return subprocess.check_output(['git', '-C', str(repo), *args])

def tree(repo):
    out = {}
    for row in git(repo, 'ls-tree', '-rz', 'HEAD').split(b'\0'):
        if not row:
            continue
        meta, name = row.split(b'\t', 1)
        mode, kind, sha = meta.decode().split()
        out[name.decode()] = (mode, kind, sha)
    return out

def blob(data):
    data = data.replace(b'\r\n', b'\n')
    return hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()

def manifest_contract(m):
    if not isinstance(m, dict):
        return ['Malformed manifest']
    issues = []
    c = m.get('androidCompatibility', {})
    if not isinstance(c, dict):
        return ['Malformed native compatibility declaration']
    unknown = set(c) - {'minBridgeVersion', 'requiredNativeFeatures'}
    if unknown:
        issues.append('Unknown compatibility fields: ' + ', '.join(sorted(unknown)))
    minimum = c.get('minBridgeVersion', m.get('minAndroidBridgeVersion', 1))
    if type(minimum) is not int or minimum < 1:
        issues.append('Malformed bridge version')
    elif minimum > REGISTRY['bridgeVersion']:
        issues.append('Native bridge upgrade required')
    required = c.get('requiredNativeFeatures', [])
    if not isinstance(required, list) or required:
        issues.append('Unapproved native feature requirements')
    groups = m.get('content_scripts', [])
    if not isinstance(groups, list):
        return issues + ['Malformed content script declarations']
    for group in groups:
        if not isinstance(group, dict):
            issues.append('Malformed content script group')
            continue
        if group.get('world') == 'MAIN':
            paths = group.get('js', [])
            if not isinstance(paths, list) or any(p not in REGISTRY['allowedMainWorld'] for p in paths):
                issues.append('Unreviewed MAIN-world script')
    return issues

def normalized_manifest(m):
    return {k: v for k, v in m.items() if k not in ('version', 'version_name')}

def classification(*, issues, changed, mismatches, version_changed, identity_verified):
    if not identity_verified:
        return 'D'
    if issues:
        return 'C' if all(x in ('Native bridge upgrade required','Unapproved native feature requirements','Unreviewed MAIN-world script') for x in issues) else 'D'
    if changed or mismatches:
        return 'D'
    # B means a version-registration candidate, never permission to merge.
    return 'B' if version_changed else 'A'

def core_probe(source, dart):
    # Extract the actual reviewed Dart replacement pairs; never infer new hashes.
    section = dart.split("if (file.endsWith('/core.js')) {", 1)[1].split("if (file.endsWith('/main.js'))", 1)[0]
    pairs = re.findall(r"\(r'''(.*?)''',\s*r'''(.*?)'''\)", section, re.S)
    if len(pairs) != 6:
        raise ValueError('Unexpected core adapter shape; manual review required')
    counts = [source.count(old) for old, _ in pairs]
    return {'anchorCounts': counts, 'unique': all(n == 1 for n in counts),
            'authority': 'diagnostic-only; no adapter applied'}

def inventory():
    files = list((ROOT/'android_app/lib').rglob('*.dart'))
    files += list((ROOT/'android_app/android/app/src/main').rglob('*.kt'))
    files += list((ROOT/'android_app/assets/native').glob('*.js'))
    files += [ROOT/'android_app/assets/js/bridge.js',ROOT/'android_app/assets/options/options-bridge.js',ROOT/'update_android.ps1',ROOT/'tools/validate_qol_bundle.py']
    pattern = re.compile(r"0\.3\.\d+|(?<![0-9a-f])[0-9a-f]{40}(?![0-9a-f])|supportsVersion|androidBridgeVersion|androidCompatibility|requiredNativeFeatures|replaceFirst|optionalModuleRejectionReason|\.endsWith\(['\"](?:/|settings/)")
    return [{'file': str(p.relative_to(ROOT)), 'line': i, 'source': line.strip()[:500]}
            for p in files for i,line in enumerate(p.read_text(encoding='utf-8').splitlines(),1) if pattern.search(line)]

def analyze(baseline, candidate, expected, tag):
    bs, cs = git(baseline,'rev-parse','HEAD').decode().strip(), git(candidate,'rev-parse','HEAD').decode().strip()
    bm = json.loads((baseline/'manifest.json').read_text())
    cm = json.loads((candidate/'manifest.json').read_text())
    identity = bs == REGISTRY['reviewedSource']['commit'] and cs == expected and cm.get('version') == tag.removeprefix('v')
    bt, ct = tree(baseline), tree(candidate)
    changed = sorted(k for k in bt.keys() | ct.keys() if bt.get(k) != ct.get(k))
    # Conservative: any non-manifest tracked-file change needs review, even docs.
    substantive = [p for p in changed if p != 'manifest.json']
    if normalized_manifest(bm) != normalized_manifest(cm):
        substantive.append('manifest.json (non-version fields)')
    features, mismatch = [], []
    for f in REGISTRY['features']:
        for path, wanted in zip(f['paths'], f['reviewed'], strict=True):
            p = candidate/path
            actual = blob(p.read_bytes()) if p.is_file() and not p.is_symlink() else None
            row = {'feature':f['id'],'path':path,'expected':wanted,'actual':actual,'matches':actual==wanted,'risk':f['risk']}
            features.append(row)
            if not row['matches']:
                mismatch.append(path)
    issues = manifest_contract(cm)
    category = classification(issues=issues, changed=substantive, mismatches=mismatch, version_changed=bm.get('version') != cm.get('version'), identity_verified=identity)
    dart = (ROOT/'android_app/lib/services/js_bundle_service.dart').read_text()
    core = candidate/'content/core.js'
    probe = core_probe(core.read_text(),dart) if core.is_file() else {'unique':False}
    return {'schema':REGISTRY['schema'],'androidSource':git(ROOT,'rev-parse','HEAD').decode().strip(),
            'baseline':bs,'candidate':cs,'tag':tag,'identityVerified':identity,'classification':category,
            'approval':False,'runtimeVerified':False,'publicationAllowed':False,
            'changedFiles':changed,'reviewRequiredFiles':substantive,'manifestIssues':issues,
            'features':features,'coreAnchorProbe':probe,
            'limitations':['A is baseline-equivalent static evidence, not device certification','B is a candidate requiring review and tests','No production runtime policy changed','Release package bytes and full native bridge behavior not yet attested']}

def main():
    p = argparse.ArgumentParser()
    p.add_argument('--baseline',type=Path,required=True)
    p.add_argument('--candidate',type=Path,required=True)
    p.add_argument('--expected-sha',required=True)
    p.add_argument('--tag',required=True)
    p.add_argument('--output',type=Path,required=True)
    args=p.parse_args()
    report=analyze(args.baseline,args.candidate,args.expected_sha,args.tag)
    report['androidInventory']=inventory()
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps({k:v for k,v in report.items() if k not in ('androidInventory','changedFiles','reviewRequiredFiles','features')},indent=2))
    print('Changed files:',len(report['changedFiles']),'Inventory evidence rows:',len(report['androidInventory']))
    for f in report['features']:
        print(f"{f['feature']}: {f['path']}: {'MATCH' if f['matches'] else 'REVIEW'}")
    if not report['identityVerified']:
        raise SystemExit('Source identity failed')

if __name__=='__main__':
    main()
