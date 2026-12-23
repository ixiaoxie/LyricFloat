import json
import re
import subprocess
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / "Sources/LyricFloat/MusicBridge.swift").read_text()
favorite, snapshot = re.findall(r'#"""\n(.*?)\n    """#', source, re.S)[:2]
mock = '''
function mockMusic() {
  return {
    running: () => true, playerState: () => 'playing', playerPosition: () => 42.5,
    currentTrack: {persistentID: () => null, name: () => 'Song', artist: () => 'Artist',
      album: () => null, duration: () => 180, favorited: () => false}
  };
}
'''
def read(script):
    return json.loads(subprocess.check_output(['/usr/bin/osascript','-l','JavaScript','-e',mock + favorite + '\n' + script],timeout=8))
result = read(snapshot.replace("Application('com.apple.Music')", "mockMusic()"))
assert result == {'state': 'playing', 'position': 42.5, 'favorited': False,
                  'track': {'id':'', 'title':'Song','artist':'Artist','album':'','duration':180,'albumArtist':''}}, result
partial = read(snapshot.replace("Application('com.apple.Music')", "{running:()=>true,playerState:()=> 'playing',playerPosition:()=>NaN,currentTrack:{name:()=>undefined}}"))
assert partial == {'state':'playing','position':None,'track':None}, partial
full = read(snapshot.replace("Application('com.apple.Music')", "{running:()=>true,playerState:()=> 'playing',playerPosition:()=>88,currentTrack:{persistentID:()=> 'id',name:()=> 'Song',artist:()=> 'Artist',album:()=> 'Album',albumArtist:()=> 'Various Artists',duration:()=>180}}"))
assert full['position'] == 88 and full['track']['id'] == 'id' and full['track']['albumArtist'] == 'Various Artists', full
for state, stub in [('closed', '{running:()=>false}'), ('stopped','{running:()=>true,playerState:()=> "stopped"}')]:
    assert read(snapshot.replace("Application('com.apple.Music')", stub)) == {'state':state}
print('PASS: temporary metadata loss, missing position, normal snapshot, stopped and closed')
