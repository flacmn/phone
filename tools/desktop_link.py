"""Desktop flacmn's Send to app server (flacmn desktop's libmn.phone and libmn.gui.phonelink), offering one album in
every format, for integration_test/receive_test.dart:
    PYTHONPATH=<a flacmn-desktop checkout> \
    LIBMN_CONFIG=$T/config.json LIBMN_DATA=$T/data LIBMN_CACHE=$T/cache \
    <flacmn-desktop checkout>/.venv/bin/python tools/desktop_link.py $T/link.json <a music folder>
It writes {"code", "port", "name"} to the first argument once it is advertising, and runs until stopped. Pairing
uses the code up, so start it again for each run of the test. The folders in WANT must be in the music folder."""
import json, sys, time
from pathlib import Path
from libmn import phone
from libmn.gui.phonelink import PhoneLink

ROOT = Path(sys.argv[2])
WANT = [("Hi Res Band/Studio Master", f) for f in ("flac16", "alac16", "aac256", "aac128", "mp3320")] + [
    ("Miles Davis/Kind of Blue (1959)", "original"), ("Björk/Homogenic", "original")]
albums = []
for folder, fmt in WANT:
    a = phone.make(phone.plan_album(ROOT, folder, fmt))
    print(a.dir, [(f.path, f.size) for f in a.files], flush=True)
    albums.append(a)
link = PhoneLink(lambda e: print("EVENT", e.get("event"), e.get("device", ""), flush=True))
st = link.start()
link.set_offer(albums)
Path(sys.argv[1]).write_text(json.dumps({"code": link.code, "port": link.port, "name": link.name}))
print("READY", st["code"], st["port"], st["addresses"], flush=True)
while True:
    time.sleep(1)
