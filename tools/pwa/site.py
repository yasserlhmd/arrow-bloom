"""Put the stable and beta builds together into one GitHub Pages site.

    python3 tools/pwa/site.py <stable-build-dir> <beta-build-dir> <out-dir>

  <out>/        stable: the link friends already have
  <out>/beta/   beta: new builds from main, first

Each build was prepared by tools/pwa/prepare.py; this fills in its channel,
so the two installs have their own name, home-screen icon, offline cache and
update stream.
"""
import json, os, shutil, sys

stable, beta, out = sys.argv[1:4]


def stamp(d, channel):
    for name in ("pwa.js", "index.service.worker.js"):
        p = os.path.join(d, name)
        if os.path.exists(p):
            s = open(p).read().replace("__CHANNEL__", channel)
            open(p, "w").write(s)
    man_path = os.path.join(d, "index.manifest.json")
    if os.path.exists(man_path):
        man = json.load(open(man_path))
        if channel == "beta":
            man["name"] = "Arrow Bloom Beta"
            man["short_name"] = "Bloom Beta"
        man["id"] = "arrow-bloom-" + channel
        json.dump(man, open(man_path, "w"), indent=1)
    if channel == "beta":
        badge_icons(d)
        html = os.path.join(d, "index.html")
        s = open(html).read()
        s = s.replace('content="Arrow Bloom">', 'content="Bloom Beta">', 1)
        s = s.replace("<title>Arrow Bloom</title>", "<title>Arrow Bloom Beta</title>", 1)
        open(html, "w").write(s)


def badge_icons(d):
    """A gold BETA band on the beta app's icons, to tell the two apart."""
    try:
        from PIL import Image, ImageDraw, ImageFont
    except ImportError:
        print("Pillow missing: beta icons keep the normal look")
        return
    for f in os.listdir(d):
        if not (f.endswith(".png") and f.startswith("index.") and ("x" in f or "icon" in f)) or f == "index.png":
            continue
        p = os.path.join(d, f)
        im = Image.open(p).convert("RGBA")
        w, h = im.size
        dr = ImageDraw.Draw(im)
        band = int(h * 0.24)
        dr.rectangle((0, h - band, w, h), fill=(233, 177, 10, 255))
        try:
            font = ImageFont.load_default(size=int(band * 0.7))
        except TypeError:
            font = ImageFont.load_default()
        box = dr.textbbox((0, 0), "BETA", font=font)
        tw, th = box[2] - box[0], box[3] - box[1]
        dr.text(((w - tw) / 2 - box[0], h - band + (band - th) / 2 - box[1]), "BETA", font=font, fill=(29, 27, 38))
        im.save(p)


if os.path.exists(out):
    shutil.rmtree(out)
shutil.copytree(stable, out)
shutil.rmtree(os.path.join(out, "beta"), ignore_errors=True)
shutil.copytree(beta, os.path.join(out, "beta"))
stamp(out, "stable")
stamp(os.path.join(out, "beta"), "beta")
shutil.copy(os.path.join(os.path.dirname(os.path.abspath(__file__)), "privacy.html"), os.path.join(out, "privacy.html"))
open(os.path.join(out, ".nojekyll"), "w").close()
print("site ready:", out)
