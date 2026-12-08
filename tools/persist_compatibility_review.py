#!/usr/bin/env python3
"""Persist trusted review artifacts to dedicated branches, never modify main."""
import hashlib,json,os,re,subprocess,sys
from pathlib import Path
from review_stable_qol import release_event
def call(*args):return subprocess.check_output(list(args),text=True).strip()
def run(*args):subprocess.run(list(args),check=True)
def remote(branch):
    return bool(call('git','ls-remote','--heads','origin','refs/heads/'+branch))
def checkout(branch,base):
    if remote(branch):
        run('git','fetch','origin','refs/heads/'+branch+':refs/remotes/origin/'+branch)
        run('git','checkout','-B',branch,'refs/remotes/origin/'+branch)
    else:run('git','checkout','-b',branch,base)
def save(path,raw):
    path.parent.mkdir(parents=True,exist_ok=True)
    if path.exists():
        if path.read_bytes()!=raw:raise ValueError('Immutable evidence conflict: '+str(path))
    else:path.write_bytes(raw)
def commit_push(branch,folder):
    run('git','add','--',str(folder))
    if subprocess.run(['git','diff','--cached','--quiet']).returncode==0:return
    run('git','-c','user.name=github-actions[bot]','-c','user.email=41898282+github-actions[bot]@users.noreply.github.com','commit','-m','Record Android compatibility review evidence')
    run('git','push','origin','HEAD:refs/heads/'+branch)
def main():
    if os.environ.get('GITHUB_REPOSITORY')!='drachescript/spicychat-qol-android' or os.environ.get('GITHUB_REF')!='refs/heads/main':raise ValueError('Writer restricted to Android main workflow')
    folder=Path(sys.argv[1]);receipt=(folder/'receipt.json').read_bytes();r=json.loads(receipt);e=r['event'];d=r['decision']
    tag=e['tag'];key=r['eventKey']
    if not re.fullmatch(r'v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)',tag) or not re.fullmatch('[a-f0-9]{64}',key):raise ValueError('Invalid review identity')
    if r['schema']!='android-stable-review/v1' or d['runtimeApproved'] is not False or d['publicationAllowed'] is not False or d['classification'] not in ('A','B','C','D'):raise ValueError('Invalid review decision')
    if e!=release_event():raise ValueError('Latest stable release changed; no stale review persisted')
    provenance=(folder/'provenance.json').read_bytes()
    patch=(folder/'review-only.diff').read_bytes() if r['patchPrepared'] else None
    if (d['classification']=='B')!=(patch is not None):raise ValueError('Invalid patch status')
    base=call('git','rev-parse','HEAD')
    if base!=call('git','ls-remote','origin','refs/heads/main').split()[0]:raise ValueError('Main changed; retry from current main')
    ledger='compatibility-evidence'
    checkout(ledger,base)
    path=Path('compatibility-evidence')/key
    save(path/'receipt.json',receipt);save(path/'provenance.json',provenance)
    if patch:save(path/'review-only.diff',patch)
    commit_push(ledger,path)
    if d['classification']=='A' and d['apkRequired'] is False:
        print('Already reviewed exact published APK input; no PR or additional APK requested.')
        return
    branch='compatibility-review/'+tag+'-'+key[:16]
    # Check all states so closing a review is respected; do not resurrect it.
    existing=json.loads(call('gh','pr','list','--state','all','--base','main','--head',branch,'--json','number,state,isDraft'))
    if existing:
        print('Existing review:',existing);return
    run('git','checkout','--detach',base)
    checkout(branch,base)
    dest=Path('docs/compatibility-reviews')/(tag+'-'+key[:16])
    save(dest/'receipt.json',receipt);save(dest/'provenance.json',provenance)
    if patch:save(dest/'review-only.diff',patch)
    commit_push(branch,dest)
    if base!=call('git','ls-remote','origin','refs/heads/main').split()[0]:raise ValueError('Main changed; review branch retained, no draft opened')
    body=('Automated review of exact stable QoL '+tag+' ('+e['commit']+').\n\n'
          'Classification: '+d['classification']+'\n\n'+d['reason']+'\n\n'
          'Evidence only. Any review-only.diff must be applied and validated manually. '
          'No runtime admission, version bump, merge, signing or APK publication. '
          'Physical-device and live WebView feature compatibility are not certified.')
    run('gh','pr','create','--draft','--base','main','--head',branch,'--title','Android compatibility review for QoL '+tag,'--body',body)
if __name__=='__main__':main()
