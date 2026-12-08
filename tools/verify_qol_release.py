#!/usr/bin/env python3
"""Read-only GitHub release evidence; no extraction or execution of archive contents."""
import hashlib,json,re,subprocess,sys,urllib.request,urllib.parse,zipfile,io,os
from pathlib import Path,PurePosixPath
REPO='drachescript/spicychat-qol-extension'
def get(url,limit=20_000_000):
    req=urllib.request.Request(url,headers={'User-Agent':'Android-Compatibility-Lab','Accept':'application/vnd.github+json'})
    # Use only the runner's existing read-only token for GitHub API metadata.
    # Never forward Authorization on a redirect or on public archive downloads.
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self,*args,**kwargs):
            return None
    token=os.environ.get('GH_TOKEN')
    parsed=urllib.parse.urlsplit(url)
    if token and parsed.scheme=='https' and parsed.netloc=='api.github.com':
        req.add_header('Authorization','Bearer '+token)
        opener=urllib.request.build_opener(NoRedirect())
    else:
        opener=urllib.request.build_opener()
    with opener.open(req,timeout=60) as response:
        data=response.read(limit+1)
    if len(data)>limit:raise ValueError('Download exceeds limit')
    return data
def digest(b):return hashlib.sha256(b).hexdigest()
def check_zip(data,version,source):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        names=z.namelist()
        if len(set(names))!=len(names):raise ValueError('Duplicate archive member')
        for n in names:
            p=PurePosixPath(n)
            if p.is_absolute() or '..' in p.parts or '\\' in n:raise ValueError('Unsafe archive path')
        if sum(i.file_size for i in z.infolist())>100_000_000:raise ValueError('Uncompressed size limit')
        if z.testzip():raise ValueError('Corrupt archive')
        m=json.loads(z.read('manifest.json'))
        if m.get('version')!=version:raise ValueError('Manifest version mismatch')
        paths=['content/core.js','content/main.js','content/chat-export.js','content/on-demand-modules.js','settings/options-section-navigation.js','settings/options-lazy-tab-cleanup.js','settings/options-account-sync.js','settings/features/options-saved-bot-managers.js']
        return [{'path':p,'identical':z.read(p)==(source/p).read_bytes()} for p in paths]
def main():
    tag,expected,root,out=sys.argv[1:]
    root=Path(root)
    if not re.fullmatch(r'v\d+\.\d+\.\d+',tag):raise ValueError('Invalid release tag')
    api=f'https://api.github.com/repos/{REPO}'
    commit=json.loads(get(f'{api}/commits/{tag}'))['sha']
    if commit!=expected or subprocess.check_output(['git','-C',str(root),'rev-parse','HEAD'],text=True).strip()!=expected:raise ValueError('Tag identity mismatch')
    release=json.loads(get(f'{api}/releases/tags/{tag}'))
    if release['draft'] or release['prerelease'] or release['tag_name']!=tag:raise ValueError('Not a stable release')
    assets={a['name']:a for a in release['assets']}
    def download(name):
        a=assets[name]
        url=f'https://github.com/{REPO}/releases/download/{tag}/{name}'
        if a['browser_download_url']!=url:raise ValueError('Unexpected asset URL')
        data=get(url)
        if len(data)!=a['size'] or a.get('digest')!='sha256:'+digest(data):raise ValueError('GitHub asset digest mismatch: '+name)
        return data
    sums={}
    for line in download('SHA256SUMS.txt').decode().splitlines():
        m=re.fullmatch(r'([a-f0-9]{64})\s+\*?([A-Za-z0-9._-]+)',line)
        if not m or m[2] in sums:raise ValueError('Invalid checksum manifest')
        sums[m[2]]=m[1]
    rows=[]
    for browser in ('chrome','firefox'):
        name=f'spicychat-qol-{tag}-{browser}.zip'
        data=download(name)
        if sums.get(name)!=digest(data):raise ValueError('Published checksum mismatch')
        rows.append({'asset':name,'sha256':digest(data),'bytes':len(data),'sourceComparisons':check_zip(data,tag[1:],root)})
    if json.loads(get(f'{api}/commits/{tag}'))['sha']!=expected:raise ValueError('Tag changed during audit')
    report={'tag':tag,'commit':expected,'releaseId':release['id'],'assets':rows,'approved':False,'fullPackageSourceAttestation':False}
    Path(out).parent.mkdir(parents=True,exist_ok=True)
    Path(out).write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report,indent=2))
    if any(not row['identical'] for asset in rows for row in asset['sourceComparisons']):raise ValueError('Selected packaged sources differ from tag')
if __name__=='__main__':main()
