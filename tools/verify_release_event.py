#!/usr/bin/env python3
"""Independently validate release notification metadata; no release authority."""
import json,re,sys,hashlib
from pathlib import Path
from verify_qol_release import get
REPO='drachescript/spicychat-qol-extension'
def validate(p,r,sha):
    if not isinstance(p,dict) or set(p)!={'schema','repository','tag','commit','releaseId','assets'}:raise ValueError('Unknown event shape')
    if p['schema']!='qol-stable-release/v1' or p['repository']!=REPO:raise ValueError('Unknown producer')
    if not isinstance(p['tag'],str) or not re.fullmatch(r'v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)',p['tag']):raise ValueError('Invalid stable tag')
    if not isinstance(p['commit'],str) or not re.fullmatch('[a-f0-9]{40}',p['commit']) or p['commit']!=sha:raise ValueError('Commit mismatch')
    if type(p['releaseId']) is not int or p['releaseId']!=r['id'] or r['draft'] or r['prerelease'] or r['tag_name']!=p['tag']:raise ValueError('Not exact stable release')
    expected={'SHA256SUMS.txt',f"spicychat-qol-{p['tag']}-chrome.zip",f"spicychat-qol-{p['tag']}-firefox.zip"}
    rows=r['assets']
    if len(rows)!=len(expected) or {a['name'] for a in rows}!=expected:raise ValueError('Unexpected asset inventory')
    assets={a['name']:a.get('digest') for a in rows}
    if p['assets']!=assets or any(not isinstance(v,str) or not re.fullmatch('sha256:[a-f0-9]{64}',v) for v in assets.values()):raise ValueError('Digest mismatch')
    return dict(eventKey=hashlib.sha256(json.dumps(p,sort_keys=True,separators=(',',':')).encode()).hexdigest(),commit=sha,tag=p['tag'],classification='D',approved=False,publicationAllowed=False)
def main():
    p=json.loads(Path(sys.argv[1]).read_text());tag=p.get('tag','')
    if not isinstance(tag,str) or not re.fullmatch(r'v\d+\.\d+\.\d+',tag):raise ValueError('Invalid tag')
    api='https://api.github.com/repos/'+REPO
    print(json.dumps(validate(p,json.loads(get(api+'/releases/tags/'+tag)),json.loads(get(api+'/commits/'+tag))['sha']),indent=2))
if __name__=='__main__':main()
