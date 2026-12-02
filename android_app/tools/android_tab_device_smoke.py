"""Android lifecycle/memory and saved-tab selection smoke. No message actions."""
import argparse, json, re, subprocess, time, xml.etree.ElementTree as ET

def main():
    p=argparse.ArgumentParser(); p.add_argument('--serial',required=True)
    p.add_argument('--package',default='uk.drache.spicychatqol')
    p.add_argument('--cycles',type=int,default=5)
    p.add_argument('--tab-a'); p.add_argument('--tab-b'); p.add_argument('--switch-cycles',type=int,default=5)
    args=p.parse_args()
    if bool(args.tab_a)!=bool(args.tab_b) or (args.tab_a and args.tab_a==args.tab_b) or not 1<=args.switch_cycles<=20:
        p.error('Supply two different existing tab titles and 1–20 switch cycles, or omit both titles.')
    if not re.fullmatch(r'[A-Za-z0-9_.]+',args.package) or not 1<=args.cycles<=20:
        p.error('Invalid package or cycles (1–20)')
    def adb(*cmd):
        return subprocess.check_output(['adb','-s',args.serial,*cmd],text=True,timeout=30,errors='replace')
    def snapshot(label):
        mem=adb('shell','dumpsys','meminfo',args.package)
        m=re.search(r'TOTAL PSS:\s*(\d+)',mem)
        if not m: m=re.search(r'^\s*TOTAL\s+(\d+)',mem,re.M)
        pid=adb('shell','pidof',args.package).strip()
        if not pid: raise RuntimeError('Application process is not running')
        return {'stage':label,'pid':pid,'pssKb':int(m.group(1)) if m else None}
    # Only use the launch intent for this installed app, never interact with
    # a browser, chat composer, settings save button, or permission prompt.
    launch=adb('shell','cmd','package','resolve-activity','--brief',args.package).strip().splitlines()[-1]
    if not launch.startswith(args.package+'/'): raise RuntimeError('No verified launch activity')
    def hierarchy():
        raw=adb('shell','uiautomator','dump','/dev/tty')
        begin=raw.find('<hierarchy'); end=raw.rfind('</hierarchy>')
        if begin<0 or end<begin: raise RuntimeError('No accessible hierarchy; stopped without tapping')
        return ET.fromstring(raw[begin:end+len('</hierarchy>')])
    def lines(node):
        return (node.get('text','')+'\n'+node.get('content-desc','')).splitlines()
    def owned(node): return node.get('package')==args.package
    def exact(tree,label): return [n for n in tree.iter('node') if owned(n) and label in lines(n)]
    def click(node):
        if not owned(node) or node.get('clickable')!='true' or node.get('enabled')!='true':
            raise RuntimeError('Target not an enabled app control; stopped')
        m=re.fullmatch(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]',node.get('bounds',''))
        if not m: raise RuntimeError('Control bounds missing')
        x1,y1,x2,y2=map(int,m.groups())
        if x2<=x1 or y2<=y1: raise RuntimeError('Invalid control bounds')
        adb('shell','input','tap',str((x1+x2)//2),str((y1+y2)//2))
    def open_sheet():
        tree=hierarchy()
        matches=[n for n in exact(tree,'Android Chat Tabs') if n.get('clickable')=='true']
        if len(matches)!=1: raise RuntimeError('Exact tab control missing/ambiguous; no tap made')
        click(matches[0]); time.sleep(.6)
        tree=hierarchy()
        if not exact(tree,'Android Chat Tabs') or not exact(tree,'Browse for another chat') or not exact(tree,'Close other chat tabs'):
            raise RuntimeError('Tab sheet not verified; no row tapped')
        return tree
    def row(tree,title):
        allowed=('Active · ', 'Retained · ', 'Sleeping · ', 'Retained · observed work · ', 'Retained · response observed · ', 'Sleeping · response observed · ')
        matches=[n for n in exact(tree,title) if n.get('clickable')=='true' and any(x.startswith(allowed) for x in lines(n))]
        if len(matches)!=1: raise RuntimeError('Exact saved tab row missing/ambiguous; no row tapped')
        return matches[0]
    rows=[snapshot('initial')]
    if args.tab_a:
        # Only explicitly named, already-open saved chats. No scrolling,
        # composer access, account actions, generation or message mutation.
        for i in range(args.switch_cycles):
            for index,title in enumerate((args.tab_a,args.tab_b)):
                tree=open_sheet(); started=time.monotonic(); click(row(tree,title)); time.sleep(1)
                tree=open_sheet(); selected=row(tree,title)
                if not any(x.startswith('Active · ') for x in lines(selected)):
                    raise RuntimeError('Selected chat identity was not verified; stopped')
                elapsed=round((time.monotonic()-started)*1000)
                adb('shell','input','keyevent','KEYCODE_BACK'); time.sleep(.4)
                sample=snapshot(f'switch-{i+1}-{index+1}'); sample['uiVerificationMs']=elapsed; rows.append(sample)
    for i in range(args.cycles):
        adb('shell','input','keyevent','KEYCODE_HOME'); time.sleep(2)
        rows.append(snapshot(f'background-{i+1}'))
        adb('shell','am','start','-n',launch); time.sleep(3)
        rows.append(snapshot(f'foreground-{i+1}'))
    print(json.dumps({'scope':'application process PSS only; renderer memory may be separate; UI verification timing includes ADB overhead',
      'cycles':args.cycles,'processChanged':len({row['pid'] for row in rows})>1,
      'samples':rows},indent=2))
if __name__=='__main__': main()
