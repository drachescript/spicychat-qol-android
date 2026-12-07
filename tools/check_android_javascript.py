#!/usr/bin/env python3
"""Bounded parallel syntax checks: same Node parser, all native JS included."""
import argparse, concurrent.futures, os, pathlib, shutil, subprocess, sys

def main():
    p=argparse.ArgumentParser();p.add_argument('--android',type=pathlib.Path,required=True);a=p.parse_args()
    node=shutil.which('node')
    if not node: raise RuntimeError('Node.js is required')
    paths=sorted({f for folder in ('js','options','native') for f in (a.android/'assets'/folder).rglob('*.js') if f.is_file()})
    if not paths: raise RuntimeError('No JavaScript files found')
    def check(path):
        r=subprocess.run([node,'--check',str(path)],capture_output=True,text=True,encoding='utf-8',errors='replace')
        return path,r.returncode,r.stdout+r.stderr
    failed=[]
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(4,os.cpu_count() or 1)) as pool:
        for path,code,output in pool.map(check,paths):
            if code: failed.append(path);print(f'[FAIL] {path}\n{output}',file=sys.stderr)
    print(f'Checked {len(paths)} JavaScript files; {len(failed)} failures.')
    return int(bool(failed))
if __name__=='__main__':sys.exit(main())
