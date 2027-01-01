#!/usr/bin/env python3
"""Orca Threads: a small, clear thread list that sits in front of Orca.

Run:   python3 orca-threads.py
Then:  http://localhost:4242

It only listens on this computer. It reads threads through Orca's own local
socket (the one the `orca` command uses) and never changes, sends to, or
starts an agent. The one action it takes is asking Orca to show a thread.
"""
import argparse, hashlib, json, os, platform, re, shutil, socket, subprocess, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PAGE = r"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Orca threads</title>
<meta name="claude:search" content="A minimal thread list for the Orca agent app. Each row shows the machine and the model in bold. Group threads by recent date, model family, model or machine, read a thread's details, and open it in Orca.">
<meta name="viewport" content="width=device-width,initial-scale=1">
<script>document.documentElement.dataset.theme=document.documentElement.dataset.theme||(matchMedia('(prefers-color-scheme: light)').matches?'light':'dark')</script>
<style>
/* ==========================================================================
   PRECISION TECHNICAL UI — UNIFIED DARK & LIGHT DESIGN SYSTEM
   Aesthetic: Linear / FabFilter / Teenage Engineering / Braun Industrial
   Usage:
     - Default (:root or [data-theme="dark"]): Anodized Dark Slate
     - Light Mode ([data-theme="light"]): Bead-Blasted Aluminum & Warm Paper
   ========================================================================== */

:root,
[data-theme="dark"] {
  /* 1. SURFACE & LUMINANCE HIERARCHY (Anodized Dark Slate — Zero Pure Black) */
  --bg-canvas:        #090A0C; /* Deepest void / workspace background */
  --surface-sunken:   #060708; /* Recessed wells: text inputs, meter tracks, XY pads */
  --surface-1:        #0E1014; /* Primary rack / module / sidebar background */
  --surface-2:        #14171D; /* Secondary panel / header bar / raised group */
  --surface-3:        #1B1F27; /* Interactive control surface (buttons, dropdowns) */
  --surface-hover:    #222731; /* Hover state for interactive controls */
  --surface-active:   #101217; /* Depressed / active button surface */
  --surface-glass:    rgba(20, 23, 29, 0.82); /* Floating HUD / command palette */

  --surface-lcd:      #050607; /* Recessed OLED readout window */
  --text-lcd:         #ECEEF2;

  /* 2. HAIRLINE BORDERS & SPECULAR LIGHTING */
  --border-subtle:    #1A1D24; /* 1px structural grid divider between panels */
  --border-default:   #242933; /* Standard control border */
  --border-strong:    #333A48; /* Highlighted or focused non-accent border */

  --light-bevel-top:  inset 0 1px 0 0 rgba(255, 255, 255, 0.06);
  --light-bevel-btn:  inset 0 1px 0 0 rgba(255, 255, 255, 0.09), 0 1px 2px 0 rgba(0, 0, 0, 0.45);
  --light-recessed:   inset 0 1px 3px 0 rgba(0, 0, 0, 0.65), 0 1px 0 0 rgba(255, 255, 255, 0.03);

  /* 3. TYPOGRAPHY & INK HIERARCHY */
  --text-primary:     #ECEEF2; /* Active parameters, titles, primary readouts */
  --text-secondary:   #949BA6; /* Standard labels, unselected tabs, body copy */
  --text-muted:       #5E6572; /* Section headers, units (Hz, dB, ms), coordinates */
  --text-disabled:    #3B404A; /* Inactive / bypassed controls */

  /* 4. HARDWARE SIGNAL ACCENTS (Strictly < 5% of viewport area) */
  --accent-primary:     #F59E0B; /* Primary active state / hardware warm LED */
  --accent-primary-dim: rgba(245, 158, 11, 0.14);
  --accent-primary-glow:0 0 8px rgba(245, 158, 11, 0.35);

  --accent-tactical:    #FF5722; /* Tactical accent / record / armed */
  --accent-tactical-dim:rgba(255, 87, 34, 0.15);

  --accent-ice:         #38BDF8; /* Modulation / CV / secondary signal path */
  --accent-ice-dim:     rgba(56, 189, 248, 0.14);

  --signal-nominal:     #10B981; /* Nominal / Locked / Synced LED */
  --signal-warning:     #EAB308; /* Headroom warning (-3dB) */
  --signal-clip:        #EF4444; /* 0dB Clip / Error / Overload */
}

[data-theme="light"] {
  /* 1. SURFACE & LUMINANCE HIERARCHY (Bead-Blasted Aluminum & Warm Paper) */
  --bg-canvas:        #E8E6E1; /* Deepest chassis / workspace backing */
  --surface-sunken:   #EAE8E3; /* Recessed wells: parameter tracks, fader wells */
  --surface-1:        #F4F3EF; /* Primary rack / module / sidebar surface */
  --surface-2:        #FAF9F6; /* Secondary panel / header bar / raised group */
  --surface-3:        #FFFFFF; /* Interactive raised keycaps (buttons, active switches) */
  --surface-hover:    #F7F6F2; /* Subtle hover state for raised controls */
  --surface-active:   #E5E3DD; /* Depressed / active button surface */
  --surface-glass:    rgba(250, 249, 246, 0.88); /* Floating HUD / command palette */

  --surface-lcd:      #181A1F; /* High-contrast charcoal LCD readout inside light chassis */
  --text-lcd:         #F3F4F6;

  /* 2. HAIRLINE BORDERS & SPECULAR LIGHTING */
  --border-subtle:    #DCDAD3; /* 1px structural grid divider between panels */
  --border-default:   #C8C5BC; /* Standard mechanical control border */
  --border-strong:    #9E9A8E; /* Highlighted or focused non-accent border */

  --light-bevel-top:  inset 0 1px 0 0 rgba(255, 255, 255, 0.85);
  --light-bevel-btn:  inset 0 1px 0 0 #FFFFFF, 0 1px 1.5px 0 rgba(20, 20, 18, 0.08), 0 0 0 0.5px rgba(20, 20, 18, 0.04);
  --light-recessed:   inset 0 1px 2.5px 0 rgba(20, 20, 18, 0.12), 0 1px 0 0 rgba(255, 255, 255, 0.8);

  /* 3. TYPOGRAPHY & INK HIERARCHY (Silkscreened Industrial Ink) */
  --text-primary:     #141518; /* Active parameters, titles, primary readouts */
  --text-secondary:   #52565E; /* Standard labels, unselected tabs, body copy */
  --text-muted:       #82868E; /* Section headers, units (Hz, dB, ms), coordinates */
  --text-disabled:    #B5B3AC; /* Inactive / bypassed controls */

  /* 4. HARDWARE SIGNAL ACCENTS */
  --accent-primary:     #D97706; /* Warm industrial amber */
  --accent-primary-dim: rgba(217, 119, 6, 0.12);
  --accent-primary-glow:0 0 6px rgba(217, 119, 6, 0.28);

  --accent-tactical:    #EA4310; /* Braun / Field international orange */
  --accent-tactical-dim:rgba(234, 67, 16, 0.12);

  --accent-ice:         #0284C7; /* Technical blueprint blue */
  --accent-ice-dim:     rgba(2, 132, 199, 0.12);

  --signal-nominal:     #059669;
  --signal-warning:     #D97706;
  --signal-clip:        #DC2626;
}

/* SHARED GEOMETRY & TYPOGRAPHY TOKENS (Both Themes) */
:root {
  --font-sans:        'Geist', -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif;
  --font-mono:        'JetBrains Mono', 'Berkeley Mono', 'Geist Mono', 'SF Mono', monospace;

  --text-2xs:         10px;    /* Micro unit labels (dB, ms, %), coordinate ticks */
  --text-xs:          11px;    /* Uppercase module headers, badge text, keybinds */
  --text-sm:          12px;    /* Standard UI controls, buttons, tree items */
  --text-base:        13px;    /* Primary body, command palette input */
  --text-lg:          15px;    /* Primary numeric readout / module title */

  --radius-none:      0px;
  --radius-xs:        2px;     /* Micro badges, meter segments, LEDs */
  --radius-sm:        3px;     /* Buttons, inputs, segmented controls */
  --radius-md:        5px;     /* Floating popovers, modals, rack modules */

  --space-1:          4px;
  --space-2:          6px;
  --space-3:          8px;
  --space-4:          12px;
  --space-5:          16px;
  --space-6:          24px;

  --header-height:    28px;
  --control-height:   24px;
  --control-height-sm:20px;
}

/* ==========================================================================
   BASE RESET & ATOMIC COMPONENT CLASSES
   ========================================================================== */
*, *::before, *::after {
  box-sizing: border-box;
  margin: 0;
  padding: 0;
}

body, .ui-canvas {
  background-color: var(--bg-canvas);
  color: var(--text-primary);
  font-family: var(--font-sans);
  font-size: var(--text-sm);
  line-height: 1.35;
  -webkit-font-smoothing: antialiased;
  user-select: none;
}

.tabular-readout {
  font-family: var(--font-mono);
  font-variant-numeric: tabular-nums;
  letter-spacing: -0.02em;
}

.ui-rack-grid {
  display: grid;
  background-color: var(--border-subtle);
  gap: 1px;
  border: 1px solid var(--border-default);
}

.ui-panel {
  background-color: var(--surface-1);
  display: flex;
  flex-direction: column;
  position: relative;
}

.ui-panel-header {
  height: var(--header-height);
  background-color: var(--surface-2);
  border-bottom: 1px solid var(--border-subtle);
  box-shadow: var(--light-bevel-top);
  padding: 0 var(--space-3);
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.ui-panel-title {
  font-size: var(--text-xs);
  font-weight: 600;
  text-transform: uppercase;
  letter-spacing: 0.07em;
  color: var(--text-secondary);
  display: flex;
  align-items: center;
  gap: var(--space-2);
}

.ui-panel-body {
  padding: var(--space-3);
  display: flex;
  flex-direction: column;
  gap: var(--space-3);
}

.ui-btn {
  height: var(--control-height);
  padding: 0 var(--space-3);
  background-color: var(--surface-3);
  color: var(--text-primary);
  border: 1px solid var(--border-default);
  border-radius: var(--radius-sm);
  box-shadow: var(--light-bevel-btn);
  font-family: var(--font-sans);
  font-size: var(--text-sm);
  font-weight: 500;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: var(--space-2);
  cursor: pointer;
  transition: background-color 80ms ease, border-color 80ms ease, transform 40ms ease;
}

.ui-btn:hover {
  background-color: var(--surface-hover);
  border-color: var(--border-strong);
}

.ui-btn:active, .ui-btn[data-state="active"] {
  background-color: var(--surface-active);
  box-shadow: var(--light-recessed);
  transform: translateY(0.5px);
}

.ui-btn-latch[data-armed="true"] {
  background-color: var(--accent-primary-dim);
  border-color: var(--accent-primary);
  color: var(--accent-primary);
}

.ui-segmented {
  display: inline-flex;
  background-color: var(--surface-sunken);
  border: 1px solid var(--border-default);
  box-shadow: var(--light-recessed);
  border-radius: var(--radius-sm);
  padding: 2px;
  gap: 2px;
}

.ui-segmented-item {
  height: var(--control-height-sm);
  padding: 0 var(--space-3);
  font-size: var(--text-xs);
  font-weight: 500;
  color: var(--text-muted);
  background: transparent;
  border: 1px solid transparent;
  border-radius: var(--radius-xs);
  cursor: pointer;
  display: flex;
  align-items: center;
}

.ui-segmented-item[data-active="true"] {
  background-color: var(--surface-3);
  color: var(--text-primary);
  border-color: var(--border-default);
  box-shadow: var(--light-bevel-btn);
}

.ui-param-row {
  display: grid;
  grid-template-columns: 1fr auto;
  align-items: center;
  gap: var(--space-3);
  min-height: var(--control-height);
}

.ui-param-label {
  font-size: var(--text-sm);
  color: var(--text-secondary);
}

.ui-param-box {
  height: var(--control-height);
  min-width: 76px;
  padding: 0 var(--space-2);
  background-color: var(--surface-sunken);
  border: 1px solid var(--border-default);
  border-radius: var(--radius-sm);
  box-shadow: var(--light-recessed);
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 3px;
  cursor: ns-resize;
}

.ui-param-box[data-display="lcd"] {
  background-color: var(--surface-lcd);
  border-color: #0F1014;
}

.ui-param-box[data-display="lcd"] .ui-param-value {
  color: var(--text-lcd);
}

.ui-param-value {
  font-family: var(--font-mono);
  font-variant-numeric: tabular-nums;
  font-size: var(--text-sm);
  font-weight: 500;
  color: var(--text-primary);
}

.ui-param-unit {
  font-family: var(--font-mono);
  font-size: var(--text-2xs);
  color: var(--text-muted);
}

.ui-fader-track {
  height: 18px;
  background-color: var(--surface-sunken);
  border: 1px solid var(--border-default);
  border-radius: var(--radius-xs);
  box-shadow: var(--light-recessed);
  position: relative;
  overflow: hidden;
  cursor: ew-resize;
  display: flex;
  align-items: center;
}

.ui-fader-fill {
  position: absolute;
  top: 0;
  bottom: 0;
  left: 0;
  background-color: var(--accent-primary-dim);
  border-right: 1.5px solid var(--accent-primary);
  pointer-events: none;
}

.ui-fader-overlay {
  position: relative;
  z-index: 1;
  width: 100%;
  padding: 0 var(--space-2);
  display: flex;
  justify-content: space-between;
  align-items: center;
  font-size: var(--text-xs);
}

.ui-led {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background-color: var(--text-disabled);
  box-shadow: inset 0 1px 1px rgba(0, 0, 0, 0.4);
  display: inline-block;
}

.ui-led[data-status="nominal"] {
  background-color: var(--signal-nominal);
  box-shadow: 0 0 5px rgba(16, 185, 129, 0.45);
}

.ui-led[data-status="active"] {
  background-color: var(--accent-primary);
  box-shadow: var(--accent-primary-glow);
}

.ui-led[data-status="clip"] {
  background-color: var(--signal-clip);
  box-shadow: 0 0 6px rgba(239, 68, 68, 0.6);
}

.ui-kbd {
  height: 16px;
  padding: 0 4px;
  background-color: var(--surface-1);
  border: 1px solid var(--border-default);
  border-radius: var(--radius-xs);
  font-family: var(--font-mono);
  font-size: var(--text-2xs);
  color: var(--text-muted);
  display: inline-flex;
  align-items: center;
}

/* ---- Orca threads ---- */
html,body{height:100%}
body{font-size:14px;line-height:1.45;user-select:auto;color-scheme:dark}
[data-theme=light] body{color-scheme:light}
button,input{font:inherit;color:inherit}
:focus-visible{outline:2px solid var(--accent-primary);outline-offset:1px}
[hidden]{display:none!important}
@media (prefers-reduced-motion:reduce){*{transition:none!important}}
.app{height:100dvh;display:grid;grid-template:auto minmax(0,1fr)/minmax(0,1fr) minmax(0,1.05fr);border:0}
.bar{grid-column:1/-1;background:var(--surface-2);padding:10px 16px;display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center}
.bar h1{font-size:15px;font-weight:650}
.bar .ui-segmented-item{height:32px;padding:0 12px;font-size:13px;color:var(--text-secondary)}
.bar .ui-segmented-item[data-active=true]{color:var(--text-primary);font-weight:650}
.find{flex:1 1 160px;min-width:0;height:38px;padding:0 12px;background:var(--surface-sunken);border:1px solid var(--border-default);border-radius:var(--radius-sm);box-shadow:var(--light-recessed);font-size:14px}
.find::placeholder{color:var(--text-secondary)}
.list,.detail{background:var(--surface-1);overflow-y:auto;min-width:0}
.g1,.g2{position:sticky;top:0;z-index:2;display:flex;justify-content:space-between;align-items:center;background:var(--surface-2);border-bottom:1px solid var(--border-subtle);padding:0 16px;height:34px;font-weight:650;font-size:14px}
.g2{position:static;background:none;height:32px;padding-left:16px;font-size:13px;color:var(--text-secondary);border:0;margin-top:4px}
.g1 span,.g2 span{color:var(--text-secondary);font-weight:400}
.row{display:grid;grid-template-columns:minmax(0,1fr) auto;border-bottom:1px solid var(--border-subtle)}
.row[data-on=true]{background:var(--surface-3)}
.row:hover{background:var(--surface-hover)}
.pick{all:unset;cursor:pointer;padding:12px 4px 12px 16px;min-width:0;display:block}
.pick:focus-visible{outline:2px solid var(--accent-primary);outline-offset:-2px}
.who{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin-bottom:6px}
.mach,.mod{font-size:13px;font-weight:700;line-height:22px;padding:0 8px;border-radius:var(--radius-xs);max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.mach{background:var(--text-primary);color:var(--surface-1)}
.mod{border:1px solid var(--border-strong);line-height:20px}
.mod.none{font-weight:400;color:var(--text-secondary);border-style:dashed}
.tt{display:block;font-size:15px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.sub{display:flex;gap:8px;align-items:center;color:var(--text-secondary);font-size:13px;margin-top:3px}
.sub b{font-weight:400;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.sub time,.sub i{flex:none;font-style:normal}
.ui-led{width:8px;height:8px;flex:none}
.go{all:unset;cursor:pointer;display:grid;place-items:center;width:52px;color:var(--text-secondary)}
.go:hover{color:var(--text-primary)}
.go:focus-visible{outline:2px solid var(--accent-primary);outline-offset:-4px}
.go svg{width:18px;height:18px}
.msg{padding:28px 20px;color:var(--text-secondary);max-width:46ch;font-size:15px}
.detail>div{padding:20px 24px 40px;max-width:760px}
.detail h2{font-size:22px;line-height:1.2;font-weight:650;overflow-wrap:anywhere}
.id{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));margin:18px 0}
.id div{background:var(--surface-2);padding:12px 14px}
.id span{display:block;font-size:13px;color:var(--text-secondary)}
.id strong{font-size:22px;line-height:1.25;overflow-wrap:anywhere}
.open{height:44px;padding:0 20px;font-size:15px;font-weight:650;background:var(--text-primary);color:var(--surface-1);border-color:var(--text-primary)}
.open:hover{background:var(--text-secondary);border-color:var(--text-secondary)}
.open[disabled]{opacity:.6;cursor:wait}
.note{min-height:22px;margin:8px 0 10px;font-size:14px;color:var(--text-secondary)}
.note.bad{color:var(--signal-clip)}
dl{display:grid;grid-template-columns:120px minmax(0,1fr);border-top:1px solid var(--border-subtle)}
dt,dd{padding:8px 0;border-bottom:1px solid var(--border-subtle);font-size:14px}
dt{color:var(--text-secondary)}dd{overflow-wrap:anywhere}
.talk{margin-top:24px}
.talk h3{font-size:15px;margin-bottom:8px}
.talk p{white-space:pre-wrap;overflow-wrap:anywhere;font-size:14px;max-height:15em;overflow:auto}
.talk section{padding:10px 0;border-top:1px solid var(--border-subtle)}
.talk h4{font-size:13px;color:var(--text-secondary);font-weight:650}
.back{display:none}
.strip{grid-column:1/-1;background:var(--surface-2);padding:8px 16px;font-size:13px;color:var(--text-secondary)}
@media(max-width:760px){
 .app{grid-template-columns:minmax(0,1fr)}
 .bar .ui-segmented{order:3;width:100%}.bar .ui-segmented-item{flex:1;justify-content:center;height:40px;padding:0 4px}
 .find{height:44px;font-size:16px}
 .detail{display:none}.app.sel .list{display:none}.app.sel .detail{display:block}
 .back{display:inline-flex;height:44px;margin-bottom:14px;font-size:14px}
 .detail>div{padding:14px 16px 40px}.id strong{font-size:18px}dl{grid-template-columns:96px minmax(0,1fr)}
}
</style>
</head>
<body>
<main class="app ui-rack-grid" id="app">
 <header class="bar">
  <h1>Orca threads</h1>
  <div class="ui-segmented" role="group" aria-label="Group threads" id="modes">
   <button class="ui-segmented-item" data-m="recent">Recent</button><button class="ui-segmented-item" data-m="family">Family</button><button class="ui-segmented-item" data-m="model">Model</button><button class="ui-segmented-item" data-m="machine">Machine</button>
  </div>
  <input class="find" id="find" type="search" placeholder="Find a thread, machine or model" aria-label="Find a thread, machine or model">
 </header>
 <div class="list" id="list"><p class="msg">Looking for threads…</p></div>
 <div class="detail" id="detail"></div>
 <p class="strip" id="strip" hidden></p>
</main>
<script>
{
const DEMO = /*@@DEMO@@*/null;
const $ = i => document.getElementById(i), esc = s => String(s ?? '').replace(/[&<>"']/g, c => '&#' + c.charCodeAt() + ';');
const STATES = {working:['Working','active'], done:['Finished','nominal'], blocked:['Needs you','clip'], waiting:['Needs you','clip']};
const AGENTS = {claude:'Claude Code', codex:'Codex', gemini:'Gemini CLI', grok:'Grok', opencode:'OpenCode', cursor:'Cursor'};
const ARROW = '<svg viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.5" aria-hidden="true"><path d="M7 4H4v10h10v-3M10 4h4v4M14 4 8 10"/></svg>';
let threads = [], sel = null, q = '', mode = 'recent', drawn = '', readFor = null, problem = null, loaded = false;
try { mode = localStorage.getItem('orca-threads-mode') || mode } catch {}
if (!document.querySelector(`[data-m="${CSS.escape(mode)}"]`)) mode = 'recent';

const ago = t => { const m = Math.max(0, (Date.now() - t) / 6e4); return !t ? '' : m < 1 ? 'now' : m < 60 ? Math.floor(m) + ' min' : m < 1440 ? Math.floor(m / 60) + ' h' : Math.floor(m / 1440) + ' d' };
const day = t => { const d = new Date(t || 0), n = new Date(); const k = Math.round((new Date(n.getFullYear(), n.getMonth(), n.getDate()) - new Date(d.getFullYear(), d.getMonth(), d.getDate())) / 864e5); return k <= 0 ? 'Today' : k === 1 ? 'Yesterday' : k < 7 ? 'This week' : 'Older' };
const modelOf = t => t.model || 'Model not reported';
const group = (a, f) => { const m = new Map; for (const t of a) { const k = f(t); m.has(k) || m.set(k, []); m.get(k).push(t) } return [...m] };

const row = t => { const s = STATES[t.state] || [t.state || 'Unknown', '']; return `<div class="row" data-id="${esc(t.id)}" data-on="${t.id === sel}">
<button class="pick" aria-pressed="${t.id === sel}"><span class="who"><span class="mach">${esc(t.machine)}</span><span class="mod ${t.model ? '' : 'none'}">${esc(t.model || t.family + ', model not reported')}</span></span>
<span class="tt">${esc(t.title)}</span><span class="sub"><span class="ui-led" data-status="${s[1]}"></span><i>${esc(s[0])}</i><time class="tabular-readout">${ago(t.updatedAt)}</time><b>${esc(t.project || t.workspace)}</b></span></button>
<button class="go" title="Open in Orca" aria-label="Open ${esc(t.title)} in Orca">${ARROW}</button></div>` };
const head = (c, k, n) => `<div class="${c}">${esc(k)}<span class="tabular-readout">${n}</span></div>`;

function drawList() {
  for (const b of $('modes').children) { b.dataset.active = b.dataset.m === mode; b.setAttribute('aria-pressed', b.dataset.m === mode) }
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  const a = threads.filter(t => { const h = [t.title, t.machine, t.model, t.modelId, t.family, t.agent, t.project, t.workspace].join(' ').toLowerCase(); return words.every(w => h.includes(w)) }).sort((x, y) => (y.updatedAt || 0) - (x.updatedAt || 0));
  let h = '';
  if (!a.length) h = `<p class="msg">${esc(problem || (!loaded ? 'Looking for threads…' : q ? 'Nothing matches that search.' : 'No threads are open in Orca. Start one there and it will appear here.'))}</p>`;
  else if (mode === 'recent') h = group(a, t => day(t.updatedAt)).map(([k, v]) => head('g1', k, v.length) + v.map(row).join('')).join('');
  else if (mode === 'family') h = group(a, t => t.family).map(([k, v]) => head('g1', k, v.length) + group(v, modelOf).map(([k2, w]) => head('g2', k2, w.length) + w.map(row).join('')).join('')).join('');
  else h = group(a, mode === 'model' ? modelOf : t => t.machine).map(([k, v]) => head('g1', k, v.length) + v.map(row).join('')).join('');
  if (h === drawn) return;
  const f = document.activeElement, id = f?.closest?.('.row')?.dataset.id, cls = f?.className;
  $('list').innerHTML = drawn = h;
  if (id) $('list').querySelector(`[data-id="${CSS.escape(id)}"] .${cls}`)?.focus({preventScroll: true});
}

function drawDetail(force) {
  const t = threads.find(x => x.id === sel);
  $('app').classList.toggle('sel', !!t);
  if (!t) { $('detail').innerHTML = '<p class="msg">Choose a thread to see its machine, model and latest messages.</p>'; readFor = null; return }
  const s = STATES[t.state] || [t.state || 'Unknown'];
  const facts = [['Family', t.family], ['Agent', AGENTS[t.agent] || t.agent], ['Model ID', t.modelId], ['State', s[0]], ['Last activity', t.updatedAt && new Date(t.updatedAt).toLocaleString([], {dateStyle: 'medium', timeStyle: 'short'})], ['Connection', t.link], ['Type', t.kind === 'chat' ? 'Chat' : 'Terminal'], ['Project', t.project], ['Workspace', t.workspace], ['Thread ID', t.session]].filter(f => f[1]);
  const dl = facts.map(f => `<dt>${f[0]}</dt><dd>${esc(f[1])}</dd>`).join('');
  if (readFor === sel && !force) { $('facts').innerHTML = dl; $('dt').textContent = t.title; $('dm').textContent = t.machine; $('dl').textContent = modelOf(t); return }
  readFor = sel;
  $('detail').innerHTML = `<div><button class="ui-btn back" id="back">All threads</button><h2 id="dt">${esc(t.title)}</h2>
<div class="id ui-rack-grid"><div><span>Machine</span><strong id="dm">${esc(t.machine)}</strong></div><div><span>Model</span><strong id="dl">${esc(modelOf(t))}</strong></div></div>
<button class="ui-btn open" id="open">Open in Orca ${ARROW.replace('<svg', '<svg width="18" height="18"')}</button><p class="note" id="note" role="status"></p>
<dl id="facts">${dl}</dl><div class="talk" id="talk"></div></div>`;
  $('detail').scrollTop = 0; talk(t);
}
async function talk(t) {
  let e = [];
  try { e = DEMO ? t.talk || [] : (await api('read/' + t.id)).entries } catch {}
  if (readFor !== t.id) return;
  if (!e.length && t.last) e = [{role: 'assistant', text: t.last}];
  $('talk').innerHTML = e.length ? '<h3>Latest messages</h3>' + e.map(m => `<section><h4>${m.role === 'user' ? 'You' : esc(modelOf(t) === 'Model not reported' ? t.family : t.model)}</h4><p>${esc(m.text)}</p></section>`).join('') : '';
}
async function api(path, opt) {
  let r; try { r = await fetch('/api/' + path, opt) } catch { throw Error('The viewer has stopped. Start orca-threads.py again.') }
  const j = await r.json(); if (!r.ok) throw Error(j.error); return j;
}
function choose(id) { sel = id; if (id) history.replaceState(null, '', '#t-' + id); else history.replaceState(null, '', location.pathname); drawList(); drawDetail() }
async function open(id) {
  if (sel !== id) choose(id);
  const b = $('open'), n = $('note'); n.className = 'note';
  if (DEMO) { n.textContent = 'This is the sample version. On your Mac, this brings Orca forward on this thread.'; return }
  b.disabled = true; n.textContent = 'Opening in Orca…';
  try { await api('open/' + id, {method: 'POST', headers: {'X-Orca-Threads': '1'}}); n.textContent = 'Showing in Orca.' }
  catch (e) { n.textContent = e.message; n.className = 'note bad' }
  b.disabled = false;
}
async function load() {
  let wait = 4000;
  if (!document.hidden) try {
    const d = DEMO || await api('threads');
    threads = d.threads; problem = null; loaded = true; if (d.pending) wait = 1000;
    const s = [DEMO && 'Sample threads, to show the layout.', d.unreachable?.length && 'Not reachable: ' + d.unreachable.join(', ') + '.', d.truncated && 'Orca has more threads than it could list.'].filter(Boolean).join(' ');
    $('strip').hidden = !s; $('strip').textContent = s;
  } catch (e) { problem = e.message; $('strip').hidden = !threads.length; $('strip').textContent = problem + ' Showing the last list.' }
  drawList(); drawDetail();
  if (!DEMO) setTimeout(load, wait);
}
$('modes').onclick = e => { const m = e.target.dataset.m; if (m) { mode = m; try { localStorage.setItem('orca-threads-mode', m) } catch {} drawList(); $('list').scrollTop = 0 } };
$('find').oninput = e => { q = e.target.value; drawList() };
$('list').onclick = e => { const r = e.target.closest('.row'); if (r) e.target.closest('.go') ? open(r.dataset.id) : choose(r.dataset.id) };
$('list').ondblclick = e => { const r = e.target.closest('.row'); if (r && !e.target.closest('.go')) open(r.dataset.id) };
$('detail').onclick = e => { if (e.target.closest('#open')) open(sel); if (e.target.closest('#back')) choose(null) };
const fromHash = () => { const m = location.hash.match(/^#t-([\w-]+)$/); sel = m ? m[1] : sel };
addEventListener('hashchange', () => { fromHash(); drawList(); drawDetail() });
fromHash();
if (!sel && DEMO && innerWidth > 760) sel = DEMO.threads[0].id;
load();
}
</script>
</body>
</html>
"""
MAC_CLI = ["/usr/local/bin/orca", "/Applications/Orca.app/Contents/Resources/bin/orca",
           os.path.expanduser("~/Applications/Orca.app/Contents/Resources/bin/orca")]
CHAT_TAB = "structured-agent-session-"


class OrcaError(Exception):
    pass


def data_dir():
    if os.environ.get("ORCA_USER_DATA_PATH"):
        return os.environ["ORCA_USER_DATA_PATH"]
    if platform.system() == "Darwin":
        return os.path.expanduser("~/Library/Application Support/orca")
    return os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "orca")


def rpc(method, params=None, timeout=15):
    """One request over Orca's local socket: a JSON line out, a JSON line back."""
    try:
        with open(os.path.join(data_dir(), "orca-runtime.json"), encoding="utf-8") as f:
            meta = json.load(f)
    except (OSError, ValueError):
        raise OrcaError("Orca isn't running on this computer. Open Orca and this page will fill in.")
    ways = meta.get("transports") or [meta.get("transport") or {}]
    path = next((t.get("endpoint") for t in ways if t.get("kind") == "unix"), None)
    if not path or not meta.get("authToken"):
        raise OrcaError("Orca is still starting. This page will keep trying.")
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(timeout)
    try:
        # Never hand Orca's key to a socket some other account put there.
        if os.lstat(path).st_uid != os.getuid():
            raise OrcaError("Orca's socket belongs to another account on this computer.")
        sock.connect(path)
        rid = str(uuid.uuid4())
        req = {"id": rid, "authToken": meta["authToken"], "method": method}
        if params is not None:
            req["params"] = params
        sock.sendall((json.dumps(req) + "\n").encode())
        buf = b""
        while True:
            chunk = sock.recv(65536)
            if not chunk:
                raise OrcaError("Orca closed the connection. It may be restarting.")
            buf += chunk
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                msg = json.loads(line) if line.strip() else {}
                if msg.get("id") != rid:
                    continue  # keepalive
                if msg.get("ok"):
                    return msg.get("result")
                err = msg.get("error") or {}
                raise OrcaError(err.get("message") or err.get("code") or "Orca refused the request.")
    except (OSError, ValueError) as e:
        raise OrcaError("Could not reach Orca (%s). Open Orca and this page will fill in." % e)
    finally:
        sock.close()


def cli(*args):
    exe = shutil.which("orca") if platform.system() == "Darwin" else shutil.which("orca-ide")
    exe = os.environ.get("ORCA_CLI") or next((p for p in MAC_CLI if os.path.exists(p)), exe)
    if not exe:
        return None
    try:
        out = subprocess.run([exe] + list(args) + ["--json"], capture_output=True, text=True, timeout=20)
        msg = json.loads(out.stdout)
        return msg.get("result") if msg.get("ok", True) else None
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


class Slow:
    """A value refreshed in the background, so the page never waits for it."""
    def __init__(self, fn, ttl, start):
        self.fn, self.ttl, self.value, self.at, self.busy = fn, ttl, start, 0, False
        self.lock = threading.Lock()

    def get(self):
        with self.lock:
            if not self.busy and time.time() - self.at > self.ttl:
                self.busy = True
                threading.Thread(target=self._run, daemon=True).start()
            return self.value

    def _run(self):
        try:
            new = self.fn()
            if new is not None:
                self.value = new
        except Exception as e:
            print("background refresh: %s" % e, file=sys.stderr)
        finally:
            with self.lock:
                self.at, self.busy = time.time(), False


def load_hosts():
    got = cli("host", "list")
    return got.get("hosts") if got else None


def load_models():
    """Chats: conversation id -> model, from Orca's own session history."""
    got = rpc("aiVault.listSessions", {"limit": 500}, 40) or {}
    out = {}
    for s in got.get("sessions") or []:
        sid = (s.get("structuredSession") or {}).get("sessionId")
        if sid and s.get("model"):
            out.setdefault(sid, s["model"])
    return out


def load_paired():
    envs = [h for h in hosts.value if h.get("kind") == "environment"]
    out = {}

    def one(h):
        got = cli("agent", "list", "--environment", h["id"])
        out[h["id"]] = {"agents": (got or {}).get("agents") or [], "ok": got is not None}
    jobs = [threading.Thread(target=one, args=(h,)) for h in envs]
    [j.start() for j in jobs]
    [j.join() for j in jobs]
    return out


hosts = Slow(load_hosts, 60, [])
models = Slow(load_models, 30, {})
paired = Slow(load_paired, 15, {})

FAMILIES = [("Claude", r"claude|opus|sonnet|haiku|fable|mythos"), ("ChatGPT", r"gpt|codex|^o\d|openai"),
            ("Gemini", r"gemini|gemma|antigravity"), ("Grok", r"grok"), ("Kimi", r"kimi|moonshot"),
            ("Mistral", r"mistral|devstral|codestral"), ("Qwen", r"qwen"), ("DeepSeek", r"deepseek"),
            ("GLM", r"glm|zcode"), ("Llama", r"llama|muse")]
# Agents that can run anyone's model: the agent's name says nothing about the family.


def family(model, agent):
    for text in (model, agent):
        for name, pat in FAMILIES:
            if text and re.search(pat, text, re.I):
                return name
    return "Other"


def nice(model):
    if not model:
        return None
    m = re.sub(r"\[.*?\]$", "", model.split("/")[-1])
    m = re.sub(r"-\d{8}$", "", m)
    c = re.match(r"claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?$", m)
    if c:
        return "%s %s" % (c[1].title(), c[2] + ("." + c[3] if c[3] else ""))
    words = [w if re.search(r"\d", w) else w.title() for w in m.split("-")]
    if words[0].lower() == "gpt" and len(words) > 1:
        words = ["GPT-" + words[1]] + words[2:]
    return " ".join(words)


targets = {}


def build():
    agents = rpc("agent.list", {}) or {}
    pane_model = {}
    try:
        tabs = rpc("session.tabs.listAll") or []
        for ws in tabs if isinstance(tabs, list) else tabs.get("snapshots") or tabs.get("worktrees") or []:
            for t in ws.get("tabs") or []:
                m = (t.get("agentStatus") or {}).get("model")
                if m and t.get("leafId"):
                    pane_model["%s:%s" % (t.get("parentTabId") or t.get("id"), t["leafId"])] = m
    except OrcaError:
        pass
    known = {h.get("id"): h for h in hosts.get()}
    chat_model, far = models.get(), paired.get()
    here = (known.get("local") or {}).get("machineName") or platform.node().split(".")[0] or "This computer"
    rows = [(None, a) for a in agents.get("agents") or []]
    for env, got in far.items():
        rows += [(env, a) for a in got["agents"]]
    out, fresh = [], {}
    for env, a in rows:
        pane = a.get("paneKey") or ""
        tab, _, leaf = pane.rpartition(":")
        chat = tab[len(CHAT_TAB):] if tab.startswith(CHAT_TAB) else None
        model = None if env else pane_model.get(pane) or chat_model.get(chat)
        hid = a.get("hostId") or "local"
        if env:
            machine, link = (known.get(env) or {}).get("name") or env, "Paired with this Mac"
        elif hid.startswith("ssh:"):
            sid = hid[4:]
            machine, link = (known.get(sid) or known.get(hid) or {}).get("name") or sid, "Over SSH"
        else:
            machine, link = here, "This computer"
        tid = hashlib.sha1(("%s|%s|%s" % (env, a.get("worktreeId"), pane)).encode()).hexdigest()[:12]
        fresh[tid] = {"env": env, "worktreeId": a.get("worktreeId"), "tabId": tab, "leafId": leaf,
                      "chat": chat, "hostId": hid, "session": a.get("orcaSessionId")}
        out.append({"id": tid, "title": a.get("title") or "Untitled thread", "machine": machine, "link": link,
                    "model": nice(model), "modelId": model, "family": family(model, a.get("agent")),
                    "agent": a.get("agent"), "state": a.get("state"), "kind": a.get("kind"),
                    "project": a.get("repo"), "workspace": a.get("workspace"), "updatedAt": a.get("updatedAt"),
                    "last": a.get("lastAssistantMessage"), "session": a.get("orcaSessionId")})
    targets.clear()
    targets.update(fresh)
    down = [(known.get(e) or {}).get("name") or e for e, g in far.items() if not g["ok"]]
    return {"threads": out, "here": here, "unreachable": down,
            "pending": any(s.busy for s in (hosts, models, paired)), "truncated": bool(agents.get("truncated"))}


def reveal(tid):
    t = targets.get(tid)
    if not t:
        raise OrcaError("That thread is no longer open in Orca.")
    want = {"worktreeId": t["worktreeId"], "tabId": t["tabId"]}
    if not t["chat"] and t["leafId"]:
        want["leafId"] = t["leafId"]
    if t["env"]:
        want["executionHostId"] = "runtime:" + t["env"]
    elif t["hostId"] != "local":
        want["executionHostId"] = t["hostId"]
    got = rpc("terminal.reveal", want, 20)
    shown = bool(((got or {}).get("reveal") or {}).get("navigated"))
    if not shown and t["chat"]:
        want["tabId"] = "agent-session:" + t["chat"]
        got = rpc("terminal.reveal", want, 20)
        shown = bool(((got or {}).get("reveal") or {}).get("navigated"))
    if not shown:
        raise OrcaError("Orca didn't show that thread. It may have just closed, or its machine may be offline.")
    if platform.system() == "Darwin":
        subprocess.run(["/usr/bin/open", "-a", "Orca"], capture_output=True)
    return {"shown": True}


def read(tid):
    t = targets.get(tid)
    if not t or not t["session"]:
        return {"entries": []}
    addr = t["session"]
    if not addr.startswith("orca_session_id:"):
        addr = "orca_session_id:" + addr
    if t["env"]:
        got = cli("agent", "read", addr, "--limit", "12", "--environment", t["env"]) or {}
    else:
        got = rpc("agent.read", {"id": addr, "limit": 12}) or {}
    return {"entries": [{"role": e.get("role"), "text": e["text"][:4000]} for e in got.get("entries") or []
                        if e.get("kind") == "message" and (e.get("text") or "").strip()][-6:]}


class Web(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def reply(self, code, body, kind="application/json"):
        raw = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(code)
        for k, v in (("Content-Type", kind + "; charset=utf-8"), ("Content-Length", str(len(raw))),
                     ("Cache-Control", "no-store"), ("X-Content-Type-Options", "nosniff"),
                     ("X-Frame-Options", "DENY"), ("Cross-Origin-Resource-Policy", "same-origin"),
                     ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; script-src "
                      "'unsafe-inline'; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'")):
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(raw)

    def ours(self):
        """Refuse other websites that try to reach this page through the browser."""
        port = self.server.server_address[1]
        return self.headers.get("Host") in ("localhost:%d" % port, "127.0.0.1:%d" % port)

    def handle_api(self, fn):
        try:
            self.reply(200, fn())
        except OrcaError as e:
            self.reply(503, {"error": str(e)})
        except Exception as e:
            print("error: %r" % e, file=sys.stderr)
            self.reply(500, {"error": "Something went wrong in the viewer: %s" % e})

    def do_GET(self):
        if not self.ours():
            return self.reply(403, {"error": "Open this page at localhost."})
        if self.path == "/":
            return self.reply(200, PAGE, "text/html")
        if self.path == "/api/threads":
            return self.handle_api(build)
        m = re.match(r"^/api/read/([0-9a-f]{12})$", self.path)
        if m:
            return self.handle_api(lambda: read(m[1]))
        self.reply(404, {"error": "Not found"})

    def do_POST(self):
        self.close_connection = True
        # A custom header can't be sent by another site without permission, which is never given.
        if not self.ours() or self.headers.get("X-Orca-Threads") != "1":
            return self.reply(403, {"error": "Refused"})
        m = re.match(r"^/api/open/([0-9a-f]{12})$", self.path)
        if m:
            return self.handle_api(lambda: reveal(m[1]))
        self.reply(404, {"error": "Not found"})


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="A clear thread list in front of Orca.")
    ap.add_argument("--port", type=int, default=4242)
    args = ap.parse_args()
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", args.port), Web)
    except OSError:
        sys.exit("Port %d is in use. Try: python3 orca-threads.py --port 4243" % args.port)
    print("Orca Threads is at http://localhost:%d  (Control-C to stop)" % args.port)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
