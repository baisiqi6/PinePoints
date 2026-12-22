#!/usr/bin/env python3
"""Build the PinePoints sprite gallery and downloadable packs without dependencies."""

import argparse
import json
import re
import sys
from html import escape
from pathlib import Path
from shutil import copyfile
from urllib.parse import quote
from zipfile import ZipFile, ZipInfo

# Running from a checkout must not leave a scripts/__pycache__ directory.
sys.dont_write_bytecode = True
from validate_themes import png_dimensions, validate_themes


ROOT = Path(__file__).resolve().parents[1]
GUIDE_URL = "https://github.com/baisiqi6/PinePoints/blob/main/Themes/README.md"
STYLE_LABELS = {"glass": "2.5D 玻璃", "pixel": "8-bit 像素"}
SOURCE_LABELS = {"builtin": "官方内置", "community": "社区精灵"}
BUILTINS = (
    ("pine-glass", "圣诞树 · 2.5D 玻璃", "glass", "晶莹 2.5D 玻璃质感圣诞树 · 树顶金星热点", "tree", 16 / 179),
    ("pine-pixel", "圣诞树 · 8-bit 像素", "pixel", "手绘复古 8-bit 像素圣诞树 · 最近邻锐利采样", "pixel_tree", 3.5 / 23),
)


def copy_preview(out, pack_id, filename, source, used):
    # Both gallery-only built-in IDs are valid community IDs. Keep their URLs distinct.
    relative = Path("sprites") / pack_id / filename
    counter = 2
    while relative in used and used[relative] != source:
        relative = relative.with_name(f"{Path(filename).stem}-{counter}.png")
        counter += 1
    if relative not in used:
        destination = out / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        copyfile(source, destination)
        used[relative] = source
    return quote(relative.as_posix())


def dimensions(size):
    return {"width": size[0], "height": size[1]}


def zip_pack(destination, pack_id, files):
    # Store the source bytes with stable entry order, timestamp and Unix file mode.
    with ZipFile(destination, "w") as bundle:
        for name, path in sorted(files.items()):
            entry = ZipInfo(f"{pack_id}/{name}", (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            bundle.writestr(entry, path.read_bytes())


def make_catalog(out, packs):
    used = {}
    catalog = []
    sprites = ROOT / "Assets/Sprites"
    for pack_id, name, style, summary, stem, hotspot in BUILTINS:
        day, night = (sprites / f"{stem}_{mode}.png" for mode in ("day", "night"))
        catalog.append({
            "id": pack_id, "key": f"builtin/{pack_id}", "name": name, "author": "PinePoints 内置", "source": "builtin",
            "style": style, "summary": summary, "version": "0.5.0", "license": "MITNC-1.0",
            "day": copy_preview(out, pack_id, day.name, day, used),
            "night": copy_preview(out, pack_id, night.name, night, used),
            "dimensions": dimensions(png_dimensions(day)),
            "nightDimensions": dimensions(png_dimensions(night)),
            "height": 42, "hotspotX": hotspot, "hotspotY": 0, "download": None,
        })

    for pack in packs:
        manifest = pack.manifest
        pack_id = manifest["id"]
        pointer = manifest["pointer"]
        day, night = pointer["day"], pointer.get("night")
        download = f"packs/{pack_id}.zip"
        zip_pack(out / download, pack_id, pack.files)
        catalog.append({
            **{key: manifest.get(key) for key in ("id", "name", "author", "style", "summary", "version", "license")},
            "source": "community", "key": f"community/{pack_id}", "download": download,
            "day": copy_preview(out, pack_id, day, pack.files[day], used),
            "night": copy_preview(out, pack_id, night, pack.files[night], used) if night else None,
            "dimensions": dimensions(pack.dimensions[day]),
            "nightDimensions": dimensions(pack.dimensions[night]) if night else None,
            "height": pointer["height"], "hotspotX": pointer["hotspotX"], "hotspotY": 0,
        })
    return catalog


def author_markup(author):
    handle = author.strip()
    if len(handle) <= 40 and re.fullmatch(r"@[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*", handle):
        return f'<a href="https://github.com/{handle[1:]}">{escape(author)}</a>'
    return escape(author)


def card_markup(index, entry):
    source = entry["source"]
    style = entry["style"]
    name = escape(entry["name"])
    width, height = entry["dimensions"]["width"], entry["dimensions"]["height"]
    download = entry["download"]
    action = (f'<a class="download" href="{escape(download)}" download>下载精灵包 (.zip) ↓</a>'
              if download else '<span class="included">已内置于 App</span>')
    return f"""
      <article class="card" data-card="{index}" data-source="{source}" data-style="{style}">
        <div class="card-preview backdrop">
          <span class="sample-no" aria-hidden="true">#{index + 1:02d}</span>
          <img class="{style}" src="{escape(entry['day'])}" width="{width}" height="{height}" alt="" loading="lazy">
          <span class="sample-size">{width} × {height} px</span>
        </div>
        <div class="card-content">
          <div class="badges"><span>{STYLE_LABELS[style]}</span><span>{SOURCE_LABELS[source]}</span></div>
          <h3>{name}</h3>
          <p class="byline">作者 {author_markup(entry['author'])}</p>
          <p class="summary">{escape(entry['summary'] or '暂无简介')}</p>
          <p class="spec">标准高度 <strong>{entry['height']:g} pt</strong></p>
          <div class="card-actions">
            <button type="button" class="try" aria-pressed="{'true' if index == 0 else 'false'}"
                    aria-label="在舞台试玩 · {name}">在舞台试玩 ↗</button>
            {action}
          </div>
        </div>
      </article>"""


PAGE = """<!doctype html>
<html lang="zh-CN" data-backdrop="light" data-lighting="day">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="description" content="为 macOS 圣诞树指针打造零代码门槛的社区精灵画廊">
  <title>PinePoints 精灵社区</title>
  <style>
    :root {
      color-scheme: light;
      --paper: #f7f8f1; --ink: #17382d; --muted: #476255; --pine: #15563e;
      --line: #ced9cc; --gold: #e5b652; --white: #fffef9; --wash: #e8efe4;
      --sans: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", system-ui, sans-serif;
      --mono: ui-monospace, "SF Mono", Menlo, Consolas, monospace;
    }
    *, *::before, *::after { box-sizing: border-box; }
    body { margin: 0; background: var(--paper); color: var(--ink); font: 16px/1.6 var(--sans); }
    a { color: var(--pine); text-underline-offset: .24em; }
    a:hover { text-decoration-thickness: 2px; }
    button, input { font: inherit; }
    button { color: inherit; cursor: pointer; }
    :focus-visible { outline: 3px solid #aa7319; outline-offset: 3px; }
    [hidden] { display: none !important; }
    .frame { width: min(1100px, calc(100% - 72px)); margin-inline: auto; }
    .masthead { display: flex; align-items: center; justify-content: space-between; gap: 12px;
      padding-block: 20px 16px; border-bottom: 1px solid var(--line); }
    .mark { display: flex; align-items: center; gap: 10px; font-weight: 750; }
    .mark svg { width: 29px; height: 29px; padding: 3px; background: var(--pine); border-radius: 7px; }
    .masthead a { font: 600 .83rem/1.4 var(--mono); }
    .hero { display: flex; justify-content: space-between; align-items: end; gap: 24px;
      padding-block: clamp(28px, 5vw, 60px) 30px; }
    .eyebrow { margin: 0 0 8px; color: var(--muted); font: 600 .75rem/1.4 var(--mono); letter-spacing: .15em; }
    h1, h2, h3, p { margin-top: 0; }
    h1 { margin-bottom: 9px; font-size: clamp(2.1rem, 5.4vw, 4.15rem); line-height: 1.13; letter-spacing: -.065em; }
    .tagline { margin-bottom: 0; color: var(--muted); font-size: clamp(.95rem, 1.7vw, 1.1rem); }
    .hero-actions { display: flex; gap: 8px; flex-wrap: wrap; }
    .button { display: inline-flex; align-items: center; justify-content: center; min-height: 44px;
      padding: 8px 13px; border: 1px solid var(--line); border-radius: 7px; background: var(--white);
      color: var(--pine); font-size: .86rem; font-weight: 650; text-decoration: none; }
    .button:hover { background: var(--wash); }
    .primary { color: var(--white); background: var(--pine); border-color: var(--pine); }
    .primary:hover { background: #1e674e; }
    .window { overflow: clip; border-radius: 17px; border: 1px solid #aebfb3;
      background: var(--white); box-shadow: 0 14px 36px #29483614, 0 2px 6px #29483613; }
    .window-bar { display: grid; align-items: center; grid-template-columns: 1fr auto 1fr; gap: 10px;
      padding: 10px 16px; background: #edf1e8; border-bottom: 1px solid #c9d5c9; }
    .window-bar h2 { margin: 0; font-size: .88rem; }
    .lights { display: flex; gap: 5px; }
    .lights i { width: 9px; height: 9px; border-radius: 50%; background: #c87561; }
    .lights i:nth-child(2) { background: #dcb254; }
    .lights i:nth-child(3) { background: #7caa8d; }
    .window-label { justify-self: end; color: var(--muted); text-align: right; font: .7rem var(--mono); }
    .backdrop { --sky: #dcece4; --horizon: #a6c9b9; --far: #8fb7a7; --near: #6c9888; --glow: #fff4c5;
      --stage-ink: #183e33; --plate: #f9fff0; --grid-cell: #b2c4b9; background-color: var(--sky); }
    [data-backdrop=dark] .backdrop, [data-lighting=night] .stage {
      --sky: #142f2b; --horizon: #28554a; --far: #3c7162; --near: #457b68; --glow: #e7d095;
      --stage-ink: #edf8ef; --plate: #183931; --grid-cell: #3b5b50;
    }
    [data-backdrop=grid] .backdrop {
      --sky: #e6eee8; --grid-cell: #c5d4cf;
      background-image: conic-gradient(var(--grid-cell) 25%, var(--sky) 0 50%, var(--grid-cell) 0 75%, var(--sky) 0);
      background-size: 24px 24px;
    }
    [data-backdrop=grid][data-lighting=night] .stage { --sky: #203a34; --grid-cell: #37534a; }
    [data-backdrop=grid] .landscape { opacity: 0; }
    .stage { position: relative; isolation: isolate; min-height: 310px; height: clamp(310px, 39vw, 440px);
      overflow: hidden; color: var(--stage-ink); touch-action: pan-y; }
    .stage:focus-visible { outline-offset: -5px; }
    .stage.tracking { cursor: none; }
    .landscape { position: absolute; inset: 0; width: 100%; height: 100%; z-index: -1; }
    .stage-note { display: flex; justify-content: space-between; align-items: start; gap: 12px;
      position: absolute; top: 15px; inset-inline: 15px; pointer-events: none; }
    .stage-note strong, .stage-note span, .stage-hint { padding: 5px 9px; border-radius: 5px; background: var(--plate); }
    .stage-note strong { font-size: .84rem; overflow-wrap: anywhere; }
    .stage-note span { flex-shrink: 0; font: .68rem/1.75 var(--mono); letter-spacing: .1em; }
    .stage-hint { position: absolute; left: 15px; bottom: 12px; margin: 0; max-width: calc(100% - 30px);
      font-size: .76rem; pointer-events: none; }
    .snow { position: absolute; inset: 0; overflow: hidden; pointer-events: none; }
    .flake { position: absolute; top: -20px; left: var(--x); width: var(--dot); height: var(--dot);
      border-radius: 50%; background: #fffef3; animation: fall var(--dur) linear var(--delay) infinite; }
    @keyframes fall {
      from { transform: translate3d(0, -10px, 0); opacity: 0; }
      14%, 85% { opacity: .88; }
      to { transform: translate3d(var(--drift), 475px, 0); opacity: 0; }
    }
    .anchor { position: absolute; left: 50%; top: max(44px, calc(50% - var(--sprite-height, 84px) / 2));
      width: 0; height: 0; pointer-events: none; }
    .pendulum { width: 0; height: 0; transform: rotate(var(--tilt, 0deg)); transition: transform 170ms ease-out; }
    .sprite { position: absolute; top: 0; left: 0; display: block; height: var(--sprite-height, 84px);
      width: auto; max-width: none; transform: translateX(var(--sprite-offset, -8.9385%)); }
    .pixel { image-rendering: pixelated; }
    .hotspot { display: none; position: absolute; top: 0; left: 0; translate: -50% -50%; width: 19px;
      height: 19px; border: 1px solid #fffdf1; border-radius: 50%; box-shadow: 0 0 0 1px #164032; }
    .hotspot::before, .hotspot::after { content: ""; position: absolute; top: 50%; left: 50%;
      translate: -50% -50%; background: #ffce64; box-shadow: 0 0 1px 1px #164032; }
    .hotspot::before { width: 19px; height: 1px; }
    .hotspot::after { width: 1px; height: 19px; }
    .show-hotspot .hotspot { display: block; }
    .control-bar { display: flex; align-items: end; flex-wrap: wrap; gap: 13px 19px; padding: 14px 17px 16px; }
    .control-bar fieldset { padding: 0; margin: 0; border: 0; min-width: 0; }
    .control-bar legend { padding: 0; margin-bottom: 4px; color: var(--muted); font-size: .73rem; font-weight: 650; }
    .segments { display: flex; flex-wrap: wrap; gap: 2px; padding: 3px; border-radius: 8px; background: #edf2ea; }
    .segments label { position: relative; cursor: pointer; }
    .segments input { position: absolute; width: 1px; height: 1px; opacity: 0; }
    .segments span { display: block; padding: 6px 9px; border-radius: 6px; font-size: .83rem; white-space: nowrap; }
    .segments input:checked + span { font-weight: 700; background: var(--white); box-shadow: 0 1px 3px #24433326; }
    .segments input:focus-visible + span { outline: 3px solid #aa7319; outline-offset: -2px; }
    .hotspot-control { display: inline-flex; align-items: center; gap: 5px; min-height: 40px; margin-inline-start: auto;
      font-size: .83rem; cursor: pointer; }
    .hotspot-control input { accent-color: var(--pine); width: 16px; height: 16px; }
    .section { margin-top: clamp(42px, 7vw, 75px); }
    .section-head { display: flex; justify-content: space-between; align-items: end; flex-wrap: wrap; gap: 8px 20px;
      padding-bottom: 14px; border-bottom: 1px solid var(--line); }
    .section h2 { margin: 0; font-size: clamp(1.65rem, 3.2vw, 2.3rem); letter-spacing: -.055em; line-height: 1.2; }
    .count { margin: 0; color: var(--muted); font: .8rem/1.5 var(--mono); }
    .filters { display: flex; flex-wrap: wrap; gap: 6px; margin-block: 15px 16px; }
    .filter { padding: 6px 12px; border: 1px solid transparent; border-radius: 999px;
      min-height: 40px; background: transparent; font-size: .85rem; }
    .filter:hover { background: var(--wash); }
    .filter[aria-pressed=true] { color: var(--white); background: var(--pine); }
    .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 278px), 1fr)); gap: 14px; }
    .card { display: flex; flex-direction: column; min-width: 0; background: var(--white);
      border: 1px solid var(--line); border-radius: 13px; overflow: clip; }
    .card:has(.try[aria-pressed=true]) { border-color: #348065; box-shadow: 0 0 0 1px #348065; }
    .card-preview { position: relative; display: grid; place-items: center; min-height: 152px;
      background-color: var(--sky); border-bottom: 1px solid var(--line); }
    .card-preview img { display: block; width: auto; height: 93px; max-width: 86%; object-fit: contain;
      filter: drop-shadow(0 6px 10px #1b3b3926); }
    .sample-no, .sample-size { position: absolute; color: var(--stage-ink); font: .74rem var(--mono);
      background: var(--plate); padding: 2px 4px; border-radius: 3px; }
    .sample-no { top: 10px; left: 11px; }
    .sample-size { bottom: 10px; right: 11px; }
    .card-content { display: flex; flex: 1; flex-direction: column; padding: 15px; }
    .badges { display: flex; gap: 5px; flex-wrap: wrap; }
    .badges span { padding: 2px 6px; border-radius: 3px; background: #eef2e8; color: var(--muted); font-size: .72rem; }
    .card[data-source=community] .badges span:last-child { background: #f9eccb; color: #604718; }
    .card h3 { margin: 8px 0 1px; font-size: 1.23rem; line-height: 1.4; overflow-wrap: anywhere; }
    .byline, .summary { overflow-wrap: anywhere; }
    .byline { margin-bottom: 11px; color: var(--muted); font-size: .78rem; }
    .summary { margin-bottom: 12px; font-size: .9rem; }
    .spec { margin-top: auto; margin-bottom: 12px; color: var(--muted); font-size: .75rem; }
    .spec strong { margin-inline-start: 3px; font-family: var(--mono); font-weight: 600; }
    .card-actions { display: flex; align-items: center; flex-wrap: wrap; gap: 8px 12px; padding-top: 10px;
      border-top: 1px solid var(--line); font-size: .79rem; }
    .try { min-height: 42px; padding: 6px 8px; border: 1px solid var(--line); border-radius: 6px;
      background: var(--white); font-weight: 650; }
    .try:hover, .try[aria-pressed=true] { background: var(--wash); }
    .download { min-height: 42px; display: inline-flex; align-items: center; font-weight: 700; }
    .included { color: var(--muted); }
    .steps { display: grid; grid-template-columns: repeat(3, 1fr); margin: 0; padding: 0; list-style: none; }
    .steps li { padding: 18px 16px 14px; min-width: 0; border-bottom: 1px solid var(--line); }
    .steps li + li { border-inline-start: 1px solid var(--line); }
    .steps h3 { margin: 5px 0 6px; font-size: 1rem; }
    .step-no { color: #76561e; font: 700 .77rem var(--mono); }
    .steps p { color: var(--muted); margin: 0; font-size: .86rem; }
    code { font-family: var(--mono); font-size: .86em; overflow-wrap: anywhere; }
    #install-path { display: block; margin-block: 8px; padding: 6px; background: var(--wash); border-radius: 4px; }
    .copy-status { margin-inline-start: 6px; font-size: .73rem; }
    footer { display: flex; justify-content: space-between; flex-wrap: wrap; gap: 6px 20px;
      margin-block: 35px 20px; color: var(--muted); font-size: .8rem; }
    @media (max-width: 815px) {
      .hero { align-items: start; flex-direction: column; gap: 16px; }
    }
    @media (max-width: 630px) {
      .frame { width: calc(100% - 28px); }
      .window-bar { padding-inline: 10px; }
      .window-label { font-size: .6rem; }
      .stage-note { inset-inline: 10px; }
      .stage-hint { left: 10px; }
      .control-bar { padding-inline: 10px; gap: 9px 12px; }
      .hotspot-control { margin-inline-start: 0; }
      .steps { grid-template-columns: 1fr; }
      .steps li + li { border-inline-start: 0; }
    }
    @media (prefers-reduced-motion: reduce) {
      .snow { display: none; }
      .pendulum { transition: none; }
    }
  </style>
</head>
<body>
  <header class="frame">
    <div class="masthead">
      <span class="mark">
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <path fill="#e5b652" d="m12 1 1 2 2 .4-1.5 1.5.3 2.1L12 6l-1.8 1 .3-2.1L9 3.4l2-.4Z"/>
          <path fill="#edf7ec" d="M12 6 6 12h3l-5 5h7v4h2v-4h7l-5-5h3Z"/>
        </svg>
        PinePoints
      </span>
      <a href="https://github.com/baisiqi6/PinePoints">GitHub 仓库 ↗</a>
    </div>
    <div class="hero">
      <div>
        <p class="eyebrow">SPRITE COMMUNITY</p>
        <h1>PinePoints 精灵社区</h1>
        <p class="tagline">为 macOS 圣诞树指针打造零代码门槛的社区精灵画廊</p>
      </div>
      <nav class="hero-actions" aria-label="下载与投稿">
        <a class="button primary" href="https://github.com/baisiqi6/PinePoints/releases/latest">下载 PinePoints v0.5.0 ↓</a>
        <a class="button" href="@@GUIDE@@">投稿你的精灵 PR ↗</a>
      </nav>
    </div>
  </header>
  <main class="frame">
    <section class="window" aria-labelledby="playground-title">
      <div class="window-bar">
        <div class="lights" aria-hidden="true"><i></i><i></i><i></i></div>
        <h2 id="playground-title">光标试玩舞台</h2>
        <span class="window-label" aria-hidden="true">CURSOR STUDIO</span>
      </div>
      <div class="stage backdrop" id="stage" tabindex="0" role="region" aria-label="精灵跟随区" aria-describedby="stage-hint">
        <svg class="landscape" viewBox="0 0 1100 420" preserveAspectRatio="xMidYMax slice" aria-hidden="true">
          <defs>
            <linearGradient id="sky" x2="0" y2="1">
              <stop stop-color="var(--sky)"/><stop offset="1" stop-color="var(--horizon)"/>
            </linearGradient>
          </defs>
          <path fill="url(#sky)" d="M0 0h1100v420H0z"/>
          <circle cx="817" cy="106" r="39" fill="var(--glow)" opacity=".84"/>
          <path fill="var(--far)" d="M0 304 109 231l62 29 135-99 86 91 70 24 138 73 117-79 82 24 133-72 168 69v129H0z"/>
          <path fill="var(--near)" d="M0 343c103 13 170-35 269-27 179 13 255 79 367 62 166-25 219-72 464-60v102H0z"/>
          <path fill="var(--near)" d="m88 254-14 29h7l-12 22h15v27h8v-27h15l-12-22h7zm48 24-11 22h6l-10 18h12v16h6v-16h12l-10-18h6zm816-23-15 29h8l-14 25h17v22h8v-22h17l-14-25h8zm42 21-11 21h6l-10 19h12v16h6v-16h12l-10-19h6z"/>
        </svg>
        <div class="snow" aria-hidden="true"></div>
        <div class="stage-note">
          <strong id="selected" aria-live="polite">@@FIRSTNAME@@</strong>
          <span id="lighting-label" aria-hidden="true">DAY / 白天</span>
        </div>
        <div class="anchor" aria-hidden="true">
          <div class="pendulum"><img class="sprite glass" id="sprite" src="@@FIRSTDAY@@" alt="" draggable="false"></div>
          <span class="hotspot"></span>
        </div>
        <p class="stage-hint" id="stage-hint">移动鼠标、触控或用方向键，让精灵跟着你走</p>
      </div>
      <div class="control-bar">
        <fieldset>
          <legend>背景</legend>
          <div class="segments">
            <label><input type="radio" name="backdrop" value="light" checked><span>浅色桌面</span></label>
            <label><input type="radio" name="backdrop" value="dark"><span>深色桌面</span></label>
            <label><input type="radio" name="backdrop" value="grid"><span>透明网格</span></label>
          </div>
        </fieldset>
        <fieldset>
          <legend>灯光</legend>
          <div class="segments">
            <label><input type="radio" name="lighting" value="day" checked><span>白天</span></label>
            <label><input type="radio" name="lighting" value="night"><span>夜间</span></label>
          </div>
        </fieldset>
        <fieldset>
          <legend>大小</legend>
          <div class="segments">
            <label><input type="radio" name="size" value="small"><span>小</span></label>
            <label><input type="radio" name="size" value="normal" checked><span>标准</span></label>
            <label><input type="radio" name="size" value="large"><span>大</span></label>
          </div>
        </fieldset>
        <label class="hotspot-control"><input id="hotspot-toggle" type="checkbox">显示热点十字</label>
      </div>
    </section>
    <section class="section" aria-labelledby="gallery-title">
      <div class="section-head">
        <div><p class="eyebrow">SPRITE LIBRARY</p><h2 id="gallery-title">精灵陈列</h2></div>
        <p class="count" id="count" aria-live="polite">@@COUNT@@ 款精灵</p>
      </div>
      <div class="filters" role="group" aria-label="筛选精灵">
        <button type="button" class="filter" data-filter="all" aria-pressed="true">全部</button>
        <button type="button" class="filter" data-filter="community" aria-pressed="false">社区投稿</button>
        <button type="button" class="filter" data-filter="builtin" aria-pressed="false">官方内置</button>
        <button type="button" class="filter" data-filter="glass" aria-pressed="false">2.5D 玻璃</button>
        <button type="button" class="filter" data-filter="pixel" aria-pressed="false">8-bit 像素</button>
      </div>
      <noscript><p>启用 JavaScript 可试玩或筛选精灵。下载链接无需 JavaScript。</p></noscript>
      <div class="cards">@@CARDS@@</div>
      <p id="empty" hidden>此分类暂时没有精灵。</p>
    </section>
    <section class="section" aria-labelledby="install-title">
      <div class="section-head">
        <div><p class="eyebrow">INSTALL &amp; CONTRIBUTE</p><h2 id="install-title">安装与投稿</h2></div>
      </div>
      <ol class="steps" role="list">
        <li><span class="step-no" aria-hidden="true">01</span><h3>下载并解压</h3>
          <p>下载精灵包，把解压后包含 <code>pack.json</code> 的文件夹放进这里。</p>
          <code id="install-path">~/Library/Application Support/PinePoints/Themes/</code>
          <button type="button" class="button" id="copy-path">复制路径</button><span class="copy-status" role="status" id="copy-status"></span>
        </li>
        <li><span class="step-no" aria-hidden="true">02</span><h3>刷新 PinePoints</h3>
          <p>按 <kbd>⌃⌥P</kbd> 打开面板，点击「精灵角色」旁边的刷新按钮，再选择新精灵。</p>
        </li>
        <li><span class="step-no" aria-hidden="true">03</span><h3>投稿你的作品</h3>
          <p>Fork 仓库，把 <code>pack.json</code> 和透明 PNG 放进 <code>Themes/&lt;id&gt;/</code>，
            然后按<a href="@@GUIDE@@">投稿指南</a>提交 PR。</p>
        </li>
      </ol>
    </section>
    <footer><span>PinePoints · macOS 光标精灵</span><a href="catalog.json">精灵索引 / catalog.json ↗</a></footer>
  </main>
  <div id="gallery-data" hidden>@@DATA@@</div>
  <script>
    (() => {
      "use strict";
      const $ = (selector) => document.querySelector(selector);
      const root = document.documentElement;
      const entries = JSON.parse($("#gallery-data").textContent);
      const cards = Array.from(document.querySelectorAll("[data-card]"));
      const filters = Array.from(document.querySelectorAll("[data-filter]"));
      const stage = $("#stage");
      const anchor = $(".anchor");
      const pendulum = $(".pendulum");
      const sprite = $("#sprite");
      const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
      const scales = { small: .72, normal: 1, large: 1.4 };
      let selected = 0;
      let size = "normal";
      let position = null;
      let tiltTimer;

      function sceneImage(entry) {
        const hasNight = root.dataset.lighting === "night" && entry.night;
        return hasNight ? [entry.night, entry.nightDimensions] : [entry.day, entry.dimensions];
      }

      function refreshStage() {
        const entry = entries[selected];
        const [url, dimensions] = sceneImage(entry);
        sprite.src = url;
        sprite.width = dimensions.width;
        sprite.height = dimensions.height;
        sprite.classList.toggle("pixel", entry.style === "pixel");
        // Keep the image's top-edge hotspot at the anchor as it scales and swings.
        sprite.style.setProperty("--sprite-offset", (-100 * entry.hotspotX) + "%");
        anchor.style.setProperty("--sprite-height", (2 * entry.height * scales[size]) + "px");
        if ($("#selected").textContent !== entry.name) $("#selected").textContent = entry.name;
        $("#lighting-label").textContent = root.dataset.lighting === "night" ? "NIGHT / 夜间" : "DAY / 白天";
      }

      function refreshCards() {
        cards.forEach((card, index) => {
          const [url, dimensions] = sceneImage(entries[index]);
          const image = card.querySelector("img");
          image.src = url;
          image.width = dimensions.width;
          image.height = dimensions.height;
          card.querySelector(".sample-size").textContent = dimensions.width + " × " + dimensions.height + " px";
        });
      }

      function place(x, y) {
        const angle = reduceMotion.matches || position === null ? 0 : Math.max(-13, Math.min(13, (x - position.x) * -.65));
        position = { x, y };
        anchor.style.left = x + "px";
        anchor.style.top = y + "px";
        pendulum.style.setProperty("--tilt", angle + "deg");
        clearTimeout(tiltTimer);
        if (angle) tiltTimer = setTimeout(() => pendulum.style.setProperty("--tilt", "0deg"), 85);
      }

      function resetPosition() {
        position = null;
        clearTimeout(tiltTimer);
        anchor.style.removeProperty("left");
        anchor.style.removeProperty("top");
        pendulum.style.removeProperty("--tilt");
        stage.classList.remove("tracking");
      }

      function track(event) {
        const rect = stage.getBoundingClientRect();
        stage.classList.toggle("tracking", event.pointerType === "mouse");
        place(event.clientX - rect.left, event.clientY - rect.top);
      }
      stage.addEventListener("pointerdown", track);
      stage.addEventListener("pointermove", track);
      stage.addEventListener("pointerleave", resetPosition);
      stage.addEventListener("pointercancel", resetPosition);
      stage.addEventListener("blur", resetPosition);
      stage.addEventListener("keydown", (event) => {
        const offsets = { ArrowLeft: [-12, 0], ArrowRight: [12, 0], ArrowUp: [0, -12], ArrowDown: [0, 12] };
        if (!Object.hasOwn(offsets, event.key)) return;
        event.preventDefault();
        const [dx, dy] = offsets[event.key];
        const width = stage.clientWidth, height = stage.clientHeight;
        const { x, y } = position || { x: anchor.offsetLeft, y: anchor.offsetTop };
        stage.classList.remove("tracking");
        place(Math.max(0, Math.min(width, x + dx)), Math.max(0, Math.min(height, y + dy)));
      });

      document.querySelector(".control-bar").addEventListener("change", (event) => {
        const input = event.target;
        if (input.name === "backdrop") root.dataset.backdrop = input.value;
        if (input.name === "lighting") {
          root.dataset.lighting = input.value;
          refreshCards();
        }
        if (input.name === "size") size = input.value;
        if (input.id === "hotspot-toggle") stage.classList.toggle("show-hotspot", input.checked);
        refreshStage();
      });

      cards.forEach((card, index) => {
        card.querySelector(".try").addEventListener("click", () => {
          cards[selected].querySelector(".try").setAttribute("aria-pressed", "false");
          selected = index;
          card.querySelector(".try").setAttribute("aria-pressed", "true");
          resetPosition();
          refreshStage();
          stage.focus({ preventScroll: true });
          stage.closest(".window").scrollIntoView({ block: "start", behavior: reduceMotion.matches ? "auto" : "smooth" });
        });
      });

      filters.forEach((filter) => {
        filter.addEventListener("click", () => {
          const key = filter.dataset.filter;
          filters.forEach((button) => button.setAttribute("aria-pressed", String(button === filter)));
          let count = 0;
          cards.forEach((card) => {
            const match = key === "all" || key === card.dataset.source || key === card.dataset.style;
            card.hidden = !match;
            if (match) count++;
          });
          $("#count").textContent = count + " 款精灵";
          $("#empty").hidden = count !== 0;
        });
      });

      $("#copy-path").addEventListener("click", async () => {
        const path = $("#install-path");
        try {
          await navigator.clipboard.writeText(path.textContent);
          $("#copy-status").textContent = "已复制";
        } catch {
          const selection = window.getSelection();
          const range = document.createRange();
          range.selectNodeContents(path);
          selection.removeAllRanges();
          selection.addRange(range);
          $("#copy-status").textContent = document.execCommand("copy") ? "已复制" : "已选中，请按 ⌘C 复制";
        }
      });

      const snow = $(".snow");
      for (let i = 0; i < 18; i++) {
        const flake = document.createElement("i");
        flake.className = "flake";
        flake.style.setProperty("--x", (i * 37 % 100) + "%");
        flake.style.setProperty("--dot", (2 + (i % 4) * .55) + "px");
        flake.style.setProperty("--dur", (8 + (i * 3 % 11)) + "s");
        flake.style.setProperty("--delay", -(i * .89) + "s");
        flake.style.setProperty("--drift", (i % 2 ? -1 : 1) * (11 + i * 2) + "px");
        snow.append(flake);
      }
      refreshStage();
    })();
  </script>
</body>
</html>
"""


def build(out):
    packs, passed = validate_themes()
    if not passed:
        return 1
    out.mkdir(parents=True, exist_ok=True)
    (out / "packs").mkdir(exist_ok=True)
    catalog = make_catalog(out, packs)
    data = json.dumps(catalog, ensure_ascii=False, indent=2, allow_nan=False)
    slots = {
        "FIRSTNAME": escape(catalog[0]["name"]),
        "FIRSTDAY": escape(catalog[0]["day"]),
        "GUIDE": GUIDE_URL,
        "COUNT": str(len(catalog)),
        "CARDS": "".join(card_markup(index, entry) for index, entry in enumerate(catalog)),
        "DATA": escape(data),
    }
    page = re.sub(r"@@([A-Z]+)@@", lambda match: slots[match[1]], PAGE)
    (out / ".nojekyll").write_bytes(b"")
    (out / "catalog.json").write_text(data + "\n", encoding="utf-8")
    (out / "index.html").write_text(page, encoding="utf-8")
    print(f"Built gallery with {len(catalog)} sprites and {len(packs)} downloadable pack(s) in {out}")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path("_site"), help="output directory (default: _site)")
    args = parser.parse_args()
    try:
        return build(args.out)
    except (OSError, ValueError) as exc:
        print(f"Gallery build failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
