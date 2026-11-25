#!/usr/bin/env python3
"""Run the production favorite JXA against a fake Music application, without controlling Music."""
from pathlib import Path
import re, subprocess
source = (Path(__file__).resolve().parents[1] / 'Sources/LyricFloat/MusicBridge.swift').read_text()
helper = re.search(r'favoriteScript = #"""(.*?)"""#', source, re.S)[1]
body = re.search(r'let script = Self.favoriteScript \+ #"""(.*?)"""#', source, re.S)[1]
base = '''
var reads=0,writes=0,changed=false;
var track={name:()=> 'Song',artist:()=> 'Artist',album:()=> 'Album',persistentID:()=> 'id',duration:()=> 200};
Object.defineProperty(track,'favorited',{get:function(){return function(){reads++;return writes>0 && reads>CONFIRM;};},set:function(v){writes++;}});
var fake={running:()=>true};
Object.defineProperty(fake,'currentTrack',{get:function(){if(changed) track.name=()=> 'Other';return track;}});
function FakeApplication(){return fake;}
function fakeDelay(){if(SWITCH) changed=true;}
'''
expected='{"id":"id","title":"Song","artist":"Artist","album":"Album","duration":200}'
for label,confirm,switch,success in [('write once',0,False,True),('stale in-process read does not fail mutation',999,False,True),('track changed before write',999,True,False)]:
    fixture=base.replace('CONFIRM',str(confirm)).replace('SWITCH',str(switch).lower())+helper+body.replace("Application('com.apple.Music')", 'FakeApplication()').replace('delay(', 'fakeDelay(')
    if switch: fixture=fixture.replace("var reads=0,writes=0,changed=false", "var reads=0,writes=0,changed=true")
    fixture+='\nfunction test(){try { var result=JSON.parse(run(['+repr(expected)+',"true"])); return JSON.stringify({ok:result,writes:writes});}catch(e){return JSON.stringify({ok:false,writes:writes});}}\ntest();'
    # Rename the entry point so osascript executes test(), not run(argv).
    fixture=fixture.replace('function run(argv)', 'function favoriteRun(argv)').replace('JSON.parse(run([','JSON.parse(favoriteRun([')
    import json
    result=subprocess.run(['/usr/bin/osascript','-l','JavaScript','-e',fixture],capture_output=True,text=True)
    if result.returncode: raise RuntimeError(result.stderr)
    actual=json.loads(result.stdout)
    assert actual=={'ok':success,'writes':1 if success else 0}, (label,actual)
    print('PASS',label)
