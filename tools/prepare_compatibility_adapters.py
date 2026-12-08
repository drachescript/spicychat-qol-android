#!/usr/bin/env python3
"""Experimental only: materialize exact reviewed transformations into a scratch directory."""
import argparse
import re
import subprocess
from pathlib import Path
from audit_android_compatibility import ROOT

def prepare(source, pairs):
    if not pairs or any(source.count(a) != 1 for a,b in pairs):
        raise ValueError('Missing or ambiguous adapter anchor; no output')
    for a,b in pairs:
        if source.count(a) != 1:
            raise ValueError('Overlapping adapter anchor')
        source = source.replace(a,b,1)
    return source

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--candidate',type=Path,required=True)
    parser.add_argument('--output',type=Path,required=True)
    args=parser.parse_args()
    dart=(ROOT/'android_app/lib/services/js_bundle_service.dart').read_text()
    results={}
    for name,next_name,count in [('core.js','main.js',6),('chat-list.js','options-protected-conversations.js',5)]:
        section=dart.split("if (file.endsWith('/"+name+"')) {",1)[1].split("if (file.endsWith('/"+next_name+"'))",1)[0]
        pairs=re.findall(r"\(r'''(.*?)''',\s*r'''(.*?)'''\)",section,re.S)
        if len(pairs)!=count:
            raise ValueError('Unexpected adapter structure: '+name)
        results[name]=prepare((args.candidate/'content'/name).read_text(),pairs)
    args.output.mkdir(parents=True,exist_ok=True)
    for name,source in results.items():
        path=args.output/name
        path.write_text(source)
        subprocess.run(['node','--check',str(path)],check=True)
    print('Experimental core and chat-list transformations syntax verified; no runtime registration.')

if __name__=='__main__': main()
