# Invented sample sessions for the website screenshots. No real meetings.
# Usage: python3 -I site_samples.py <folder> <en|sk> [screen.png]. The folder is deleted and made again.
# With screen.png, the "sprint planning" session gets real media for the video export window: a video of
# this invented screen, quiet noise as audio (ffmpeg) and a transcript in JSON.
import json, os, sys, uuid, datetime as dt, shutil, subprocess
root = sys.argv[1]
lang = sys.argv[2] if len(sys.argv) > 2 else "en"
screen = sys.argv[3] if len(sys.argv) > 3 else None
shutil.rmtree(root, ignore_errors=True); os.makedirs(root)
now = dt.datetime.now().astimezone()
today = now.replace(hour=0, minute=0, second=0, microsecond=0)
T = {
 "en": {"weekly": "weekly sync", "sprint": "sprint planning", "client": "client onboarding", "retro": "team retro"},
 "sk": {"weekly": "týždenný sync", "sprint": "plánovanie sprintu", "client": "onboarding klienta", "retro": "retro tímu"},
}[lang]
def slug(t): return t.replace(" ", "_")
# Invented transcript of the sprint planning: (minute, speaker, text).
LINES = {
 "en": [(0.1, "ja", "Good morning. Let's plan sprint 42."), (1.5, "ostatní", "The goal is the new onboarding by December 15."),
        (6, "ostatní", "Dark mode is almost done. It needs a review."), (12, "ja", "Who takes the export to PDF?"),
        (14, "ostatní", "I can take it after the onboarding."), (21, "ja", "Next: the new team settings."),
        (25, "ostatní", "Here is the demo of the new onboarding."), (27, "ostatní", "The first step asks for the team name."),
        (31, "ja", "Good. Can we skip the invitations step?"), (34, "ostatní", "Yes, the button is at the bottom right."),
        (40, "ja", "Let's look at the risks."), (45, "ostatní", "The faster search depends on the new index."),
        (50, "ja", "Thank you all. See you at the review.")],
 "sk": [(0.1, "ja", "Dobré ráno. Naplánujme sprint 42."), (1.5, "ostatní", "Cieľ je nový onboarding do 15. decembra."),
        (6, "ostatní", "Tmavý režim je skoro hotový. Potrebuje review."), (12, "ja", "Kto si vezme export do PDF?"),
        (14, "ostatní", "Vezmem si ho po onboardingu."), (21, "ja", "Ďalej: nové nastavenia tímu."),
        (25, "ostatní", "Tu je ukážka nového onboardingu."), (27, "ostatní", "Prvý krok sa pýta na názov tímu."),
        (31, "ja", "Dobre. Dá sa krok s pozvánkami preskočiť?"), (34, "ostatní", "Áno, tlačidlo je vpravo dole."),
        (40, "ja", "Pozrime sa na riziká."), (45, "ostatní", "Rýchlejšie hľadanie závisí od nového indexu."),
        (50, "ja", "Ďakujem všetkým. Uvidíme sa na review.")],
}[lang]
def ff(*args): subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args], check=True)
def real_media(d, name, seconds):
    ff("-loop", "1", "-framerate", "1", "-i", screen, "-t", str(seconds), "-c:v", "libx264", "-tune", "stillimage",
       "-pix_fmt", "yuv420p", "-r", "1", os.path.join(d, "recording.mov"))
    for track, color in (("system", "pink"), ("mic", "brown")):
        ff("-f", "lavfi", "-i", f"anoisesrc=color={color}:amplitude=0.01:duration={seconds}", "-ac", "1",
           "-c:a", "aac", "-b:a", "24k", os.path.join(d, "audio", f"{track}.m4a"))
    segments = []
    for i, (minute, speaker, text) in enumerate(LINES):
        start = minute * 60
        end = min(start + 8, LINES[i + 1][0] * 60 if i + 1 < len(LINES) else seconds)
        segments.append({"start": start, "end": end, "speaker": speaker, "text": text})
    json.dump({"engine": "whisperkit", "language": lang, "segments": segments},
              open(os.path.join(d, f"{name}_transcript.json"), "w"), ensure_ascii=False, indent=1)
# (day offset, hour, minute, minutes, topic key or None, transcript?, outputs count, imported?, media MB)
S = [
 (0, 9, 0, 45, "weekly", True, 1, False, 38),
 (-1, 15, 30, 25, None, True, 0, False, 22),
 (-1, 10, 0, 52, "sprint", True, 2, False, 51),
 (-1, 9, 0, 18, None, False, 0, False, 15),
 (-2, 14, 0, 38, "client", True, 1, True, 31),
 (-3, 11, 0, 41, "retro", True, 1, False, 35),
]
for off, h, m, mins, key, tr, nout, imp, mb in S:
    start = today + dt.timedelta(days=off, hours=h, minutes=m)
    end = start + dt.timedelta(minutes=mins)
    name = start.strftime("%Y-%m-%d_%H-%M-%S")
    d = os.path.join(root, name)
    for sub in ("audio", "frames", "outputs"): os.makedirs(os.path.join(d, sub))
    if screen and key == "sprint":
        real_media(d, name, mins * 60)
    else:
        with open(os.path.join(d, "audio", "system.m4a"), "wb") as f: f.write(os.urandom(int(mb * 0.25e6)))
        with open(os.path.join(d, "audio", "mic.m4a"), "wb") as f: f.write(os.urandom(int(mb * 0.15e6)))
        with open(os.path.join(d, "recording.mov"), "wb") as f: f.write(os.urandom(int(mb * 0.6e6)))
    outs = []
    if tr:
        with open(os.path.join(d, f"{name}_transcript.md"), "w") as f:
            f.write("# Transcript\n\n**[00:00:04] others:** Good morning.\n\n**[00:00:09] me:** Let's start.\n")
    day = start.strftime("%Y-%m-%d")
    for i in range(nout):
        fn = f"{day}_meetingsummary_{slug(T[key])}" + ("" if i == 0 else f"_v{i+1}") + ".md"
        p = os.path.join(d, "outputs", fn)
        with open(p, "w") as f: f.write(f"# {T[key]}\n\n## Decisions\n\n- Example decision.\n")
        t = (end + dt.timedelta(minutes=4 + 30 * i)).timestamp(); os.utime(p, (t, t))
        outs.append(fn)
    meta = {
        "id": str(uuid.uuid4()).upper(),
        "startedAt": start.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "endedAt": end.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "timeZone": "Europe/Bratislava",
        "displayName": None if imp else "Built-in Retina Display",
        "microphoneName": None if imp else "MacBook Pro Microphone",
        "video": "recording.mov",
        "audioTracks": [{"file": "audio/system.m4a", "speaker": "ostatní", "offset": 0}, {"file": "audio/mic.m4a", "speaker": "ja", "offset": 0}],
        "sourceEvents": [],
        "transcription": "done" if tr else "pending",
        "outputs": outs,
        "appVersion": "1.3.0",
        "source": "imported" if imp else "recorded",
    }
    if imp: meta["importedFileName"] = "client-call.m4a"
    meta = {k: v for k, v in meta.items() if v is not None}
    json.dump(meta, open(os.path.join(d, "session.json"), "w"), indent=2)
print("ok", len(S))
