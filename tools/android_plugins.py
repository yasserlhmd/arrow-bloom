"""Put the AdMob and Google Play Billing plugins into the Android build (CI).

    python3 tools/android_plugins.py <download-dir> <game-dir> <admob-app-id>

<download-dir> holds what the Build workflow downloaded:
  admob/x/            the poing-godot-admob-v*.zip release, unzipped
  admob-android/      android-template-v<godot>.zip (native AdMob libraries)
  billing/x/          the GodotGooglePlayBilling release, unzipped

It copies both addons into <game-dir>/addons, unpacks the native AdMob
libraries into addons/admob/android/bin, turns both editor plugins on in
project.godot and writes the AdMob App ID into the plugin's project settings.
The game itself never references the plugins' classes directly, so builds
without them (web, tests) are unchanged.
"""
import os, re, shutil, sys, zipfile

dl, game, app_id = sys.argv[1:4]
addons = os.path.join(game, "addons")
proj = os.path.join(game, "project.godot")


def find_plugin_dirs(root):
    out = []
    for d, _dirs, files in os.walk(root):
        if "plugin.cfg" in files:
            out.append(d)
    return out


def copy_dir(src, name):
    dst = os.path.join(addons, name)
    if os.path.exists(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst)
    print("added", dst)
    return dst


enabled = []

# AdMob addon (addons/admob, plus anything else the zip ships under addons/).
admob_dirs = [d for d in find_plugin_dirs(os.path.join(dl, "admob", "x")) if os.path.basename(d) == "admob"]
if not admob_dirs:
    sys.exit("AdMob addon not found in the release zip")
src_addons = os.path.dirname(admob_dirs[0])
for name in os.listdir(src_addons):
    p = os.path.join(src_addons, name)
    if os.path.isdir(p):
        d = copy_dir(p, name)
        if os.path.exists(os.path.join(d, "plugin.cfg")):
            enabled.append("res://addons/%s/plugin.cfg" % name)


# Native AdMob libraries for this Godot version (or the newest older one).
def ver(fn):
    m = re.search(r"v(\d+(?:\.\d+)*)", fn)
    return tuple(int(x) for x in m.group(1).split(".")) if m else ()


godot = tuple(int(x) for x in os.environ.get("GODOT_VERSION", "9.9.9").split("."))
zips = sorted((f for f in os.listdir(os.path.join(dl, "admob-android")) if f.endswith(".zip")), key=ver)
fit = [z for z in zips if ver(z) <= godot] or zips
if not fit:
    sys.exit("no android-template zip for AdMob")
bin_dir = os.path.join(addons, "admob", "android", "bin")
os.makedirs(bin_dir, exist_ok=True)
with zipfile.ZipFile(os.path.join(dl, "admob-android", fit[-1])) as z:
    z.extractall(bin_dir)
print("admob android libs:", fit[-1], "->", sorted(os.listdir(bin_dir))[:20])

# Google Play Billing addon.
bill = [d for d in find_plugin_dirs(os.path.join(dl, "billing", "x")) if "billing" in os.path.basename(d).lower()]
if not bill:
    sys.exit("Play Billing addon not found in the release zip")
name = os.path.basename(bill[0])
copy_dir(bill[0], name)
enabled.append("res://addons/%s/plugin.cfg" % name)

# Turn the editor plugins on (their export plugins add the AARs/manifest).
s = open(proj).read()
m = re.search(r'^enabled=PackedStringArray\((.*)\)$', s, re.M)
have = re.findall(r'"([^"]+)"', m.group(1)) if m else []
for e in enabled:
    if e not in have:
        have.append(e)
line = "enabled=PackedStringArray(%s)" % ", ".join('"%s"' % h for h in have)
if m:
    s = s[:m.start()] + line + s[m.end():]
else:
    s += "\n[editor_plugins]\n\n%s\n" % line

# AdMob App ID: find the plugin's own setting names instead of guessing.
keys = set()
for d, _dirs, files in os.walk(os.path.join(addons, "admob")):
    for f in files:
        if f.endswith(".gd"):
            t = open(os.path.join(d, f), encoding="utf-8", errors="ignore").read()
            keys.update(re.findall(r'"(admob/[A-Za-z0-9_/]+)"', t))
print("admob settings seen:", sorted(keys))
# Diagnostic: where does this plugin version keep the App ID?
for d, _dirs, files in os.walk(os.path.join(addons, "admob")):
    for f in files:
        fp = os.path.join(d, f)
        if f.endswith((".cfg", ".json")) and "/ios/" not in fp:
            print("admob file:", os.path.relpath(fp, addons))
        if f.endswith((".gd", ".cfg")) and "/ios/" not in fp:
            for n, ln in enumerate(open(fp, encoding="utf-8", errors="ignore"), 1):
                if re.search(r"app_?id|application_id|\.cfg|ConfigFile", ln, re.I):
                    print("  %s:%d: %s" % (os.path.relpath(fp, addons), n, ln.strip()[:200]))
settings = {}
for k in keys:
    kl = k.lower()
    if "android" in kl and ("app_id" in kl or kl.endswith("/id")):
        settings[k] = '"%s"' % app_id
    elif "android" in kl and kl.endswith("enabled"):
        settings[k] = "true"


def set_setting(s, key, value):
    section, _, sub = key.partition("/")
    head = "[%s]" % section
    if head not in s:
        s += "\n%s\n\n%s=%s\n" % (head, sub, value)
        return s
    i = s.index(head) + len(head)
    nxt = s.find("\n[", i)
    body = s[i:nxt if nxt >= 0 else len(s)]
    pat = re.compile(r"^%s=.*$" % re.escape(sub), re.M)
    if pat.search(body):
        body = pat.sub("%s=%s" % (sub, value), body)
    else:
        body = body.rstrip("\n") + "\n%s=%s\n\n" % (sub, value)
    return s[:i] + body + (s[nxt:] if nxt >= 0 else "")


for k, v in sorted(settings.items()):
    s = set_setting(s, k, v)
    print("set", k, "=", v)
if not settings:
    print("::warning::no AdMob App ID setting found in the plugin; the App ID is not set")
open(proj, "w").write(s)
print("plugins on:", have)
