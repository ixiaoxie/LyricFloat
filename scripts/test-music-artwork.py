import re
import subprocess
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / "Sources/LyricFloat/MusicBridge.swift").read_text()
script = re.search(r'(?s)let script = #"""\n(.*?)\n\s*"""#', source.split('func artwork(for track:')[1])[1]

# Replace Music's application target and dictionary terms with a local script
# object so the production comparison and control flow still run.
script = (script.replace('tell application id "com.apple.Music"', 'tell mockPlayer')
          .replace('current track', 'its playingTrack')
          .replace('persistent ID', 'trackID')
          .replace('raw data of artwork 1 of t', 'coverBytes of t'))
# Standard Additions file I/O is unavailable in the restricted runner.
script = re.sub(r'(?s)set f to open for access .*?return "ok"', 'return cover', script)

track = '{name:"勇气", artist:"张震岳", album:"专辑", trackID:"A", duration:255.9, coverBytes:"cover A"}'
other = track.replace('trackID:"A"', 'trackID:"B"').replace('cover A', 'cover B')

def check(label, current, expected, *, switched_to=None, track_id="A", duration="255"):
    stub = f'script mockPlayer\nproperty running : true\nproperty playingTrack : {current}\nend script\n'
    tested_script = script
    if switched_to:
        tested_script = tested_script.replace(
            'set cover to coverBytes of t',
            f'set cover to "cover B"\nset its playingTrack to {switched_to}')
    result = subprocess.run(
        ["/usr/bin/osascript", "-e", stub + tested_script, "/unused",
         "勇气", "张震岳", "专辑", track_id, duration],
        capture_output=True, text=True, timeout=8)
    assert result.returncode == 0, (label, result.stderr)
    assert result.stdout.strip() == ("cover A" if expected else ""), (label, result.stdout)
    print("PASS:", label)

check("stable track", track, True)
check("wrong artist with the same title and duration",
      track.replace('artist:"张震岳"', 'artist:"周杰伦"').replace('cover A', 'cover B'),
      False, track_id="")
check("different persistent ID with the same metadata", other, False)
check("different duration with no expected ID", track, False, track_id="", duration="254")
check("stable track without a persistent ID", track.replace('trackID:"A"', 'trackID:missing value'),
      True, track_id="")
check("track switches during artwork read", track, False, switched_to=other)
check("track switches during artwork read with no expected ID", track, False,
      switched_to=other, track_id="")
