#!/usr/bin/env python3
"""Shadow selector: preserve existing version gates and report hypothetical reuse."""
import json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
REG=json.loads((ROOT/'tools/android_adapter_registry.json').read_text())
def select_export(version,source):
    rows=[r for r in REG['exportRules'] if version in r['versions'] and source==r['source']]
    if len(rows)>1: raise ValueError('Ambiguous export mapping')
    return rows[0]['asset'] if rows else None

def select_settings(version,files):
    if version not in REG['settingsVersions']: return {}
    return {r['path']:r['asset'] for r in REG['settingsRules']
            if files.get(r['path'])==(r['sources'].get(version) if 'sources' in r else r['source'])}

def shadow_reuse(feature,reference,candidate,*,bridge,verified):
    # No expansion of runtime authorization: a match is evidence only.
    if not verified or type(bridge) is not int or bridge!=REG['bridgeVersion']:
        return {'status':'blocked','reason':'unverified identity or native protocol'}
    if feature=='export':
        paths=['content/chat-export.js','content/core.js','content/main.js','content/on-demand-modules.js','content/feature-lifecycle.js','shared/feature-registry.js']
    elif feature=='settings':
        paths=[r['path'] for r in REG['settingsRules']]+['options.html','options.js','shared/feature-registry.js','content/core.js']
    else: return {'status':'blocked','reason':'unknown feature'}
    changed=[p for p in paths if not reference.get(p) or reference.get(p)!=candidate.get(p)]
    return {'status':'review' if changed else 'same-sampled-dependencies','changedDependencies':changed,'runtimeApproved':False}

def main():
    snapshots=REG['snapshots']
    reference=next(r for r in snapshots if r['commit']=='a49a786f1d37ffda7960b2ddcfe2c1fd7458aabf')
    for s in snapshots:
        files=s['files']
        print(json.dumps({'version':s['version'],'commit':s['commit'],
          'legacyExport':select_export(s['version'],files['content/chat-export.js']),
          'legacySettings':select_settings(s['version'],files),
          'shadowExport':shadow_reuse('export',reference['files'],files,bridge=1,verified=True),
          'shadowSettings':shadow_reuse('settings',reference['files'],files,bridge=1,verified=True)}))
if __name__=='__main__':main()
