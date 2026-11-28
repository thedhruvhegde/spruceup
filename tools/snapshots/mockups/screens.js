// Spruce Up screen mockups. Every box position, size and string below comes from
// the controller code (cited per screen) or from ui_data.js, which the real
// pure modules computed (Layout.breakpoint, Toolbar.cameraBar / aboveDock,
// TextScale, ThemeExplain, Podium, Standings, Variants, Format, Stars...).
(function () {
  const D = window.UI_DATA;
  const P = new URLSearchParams(location.search);
  const screen = P.get("s") || "build";
  const orient = P.get("o") || "landscape";
  const L = D[orient];
  const W = L.w, H = L.h;
  const T = D.ui;
  const ROOMS = "../../../docs/snapshots/rooms/";
  const BG = "bg/";

  // ---------------------------------------------------------------- tokens -> CSS
  const root = document.documentElement.style;
  root.setProperty("--vw", W + "px");
  root.setProperty("--vh", H + "px");
  for (const [k, v] of Object.entries(T.colors)) root.setProperty("--" + k, v);
  for (const [k, v] of Object.entries(T.radius)) root.setProperty("--r-" + k, v + "px");
  for (const [k, v] of Object.entries(L.textSizes)) root.setProperty("--ts-" + k, v + "px");
  root.setProperty("--cardGap", T.layout.cardGap + "px");

  const body = document.body;
  function h(tag, cls, style, ...kids) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (style) Object.assign(e.style, style);
    for (const k of kids.flat()) {
      if (k == null) continue;
      e.append(k instanceof Node ? k : document.createTextNode(String(k)));
    }
    return e;
  }
  const px = (n) => n + "px";
  function at(e, x, y, w, hgt) {
    e.classList.add("abs");
    e.style.left = px(x); e.style.top = px(y);
    if (w != null) e.style.width = px(w);
    if (hgt != null) e.style.height = px(hgt);
    return e;
  }
  function world(src, filter) {
    const w = h("div", "world", { backgroundImage: `url(${src})` });
    if (filter) w.style.filter = filter;
    body.append(w);
  }
  function sky() {
    // Hub world is not rendered: a plain sky in the hub preset colours (data/visuals.json "hub")
    body.append(h("div", "world", { background: "linear-gradient(180deg,#9C93A6 0%,#D9CBE0 55%,#EADFCC 100%)" }));
  }
  const tag = (txt) => body.append(h("div", "label-tag", null, txt));

  // ---------------------------------------------------------------- components
  function iconButton(glyph, opts = {}) {
    const size = opts.size || 48;
    const e = h("div", "ib" + (opts.showLabel ? " lbl" : "") + (opts.sel ? " sel" : "") + (opts.primary ? " primary" : ""));
    const c = h("div", "circle emoji", { width: px(size), height: px(size) }, glyph);
    e.append(c);
    if (opts.badge) {
      e.style.position = "relative";
      e.append(h("div", "abs", {
        right: px(opts.showLabel ? 6 : -4), top: px(-4), minWidth: "20px", height: "20px", borderRadius: "10px",
        background: "var(--accent)", color: "var(--accentInk)", fontSize: "var(--ts-caption)", fontWeight: 500,
        display: "flex", alignItems: "center", justifyContent: "center", padding: "0 5px",
      }, opts.badge));
    }
    if (opts.showLabel) e.append(h("div", "cap", null, opts.label || ""));
    return e;
  }
  function button(text, opts = {}) {
    const cls = ["btn"];
    if (opts.h44) cls.push("h44");
    if (opts.caption) cls.push("cap");
    if (opts.style) cls.push(opts.style);
    if (opts.sel) cls.push("sel");
    const e = h("div", cls.join(" "));
    if (opts.icon) e.append(h("span", "emoji", null, opts.icon));
    e.append(h("span", null, null, text));
    return e;
  }
  function tabs(list, selected, height) {
    const t = h("div", "tabs");
    for (const x of list) {
      const b = h("div", "tab" + (height === 48 ? " h48" : "") + (x.id === selected ? " on" : ""), null,
        x.icon ? `${x.icon} ${x.label}` : x.label);
      t.append(b);
    }
    return t;
  }
  function ring(text, lit, urgency) {
    const n = T.timer.ringDots;
    const r = h("div", "ring");
    const col = { calm: "var(--secondary)", warn: "var(--warn)", urgent: "var(--bad)", done: "var(--inkSoft)" }[urgency] || "var(--secondary)";
    for (let i = 0; i < n; i++) {
      const a = (i / n) * 2 * Math.PI;
      const d = h("div", "dot", {
        left: (50 + Math.sin(a) * 42) + "%", top: (50 - Math.cos(a) * 42) + "%",
        background: i < lit ? col : "var(--surfaceSunken)", borderRadius: urgency === "urgent" ? "1px" : "2px",
      });
      r.append(d);
    }
    r.append(h("div", "time", null, text));
    return r;
  }

  // HUD (src/client/controllers/HUD.luau): bar at (8, 8), row1 56 px: ring | prompt card | gear;
  // row2 (build only): item chip, light chip, preview button, photo, emote.
  function hud(o) {
    const bar = at(h("div", "layer"), 8, 8, W - 16, null);
    bar.style.bottom = "auto";
    const row1 = h("div", "abs", { left: 0, top: 0, width: px(W - 16), height: "56px" });
    row1.append(o.timer === false ? h("div") : ring(o.timer || D.hud.timer, o.lit ?? D.hud.litDots, o.urgency || D.hud.urgency));
    const card = at(h("div", "prompt"), 64, 0, W - 16 - (56 + 8 + 48 + 8), 56);
    card.append(h("div", "t-caption c-soft", { height: "45%", whiteSpace: "nowrap" }, o.phase));
    card.append(h("div", "t-title c-ink", { whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }, o.prompt || ""));
    row1.append(card);
    const gear = at(iconButton("⚙"), W - 16 - 48, 4);
    row1.append(gear);
    bar.append(row1);
    let y = 56 + 6;
    if (o.row2) {
      const row2 = at(h("div", "row", { gap: "6px", flexWrap: "wrap" }), 0, y, W - 16, null);
      const chip = (g, txt, lvl) => h("div", "chip", null, h("span", "emoji", { width: "20px", textAlign: "center" }, g), h("span", null, null, txt),
        lvl === "near" ? h("span", "c-warn", null, T.glyphs.warn) : lvl === "full" ? h("span", "c-bad", null, T.glyphs.bad) : null);
      row2.append(chip("🪑", D.hud.items, D.hud.itemsLevel), chip("💡", D.hud.lights, D.hud.lightsLevel));
      row2.append(button("How is my room doing?", { icon: "✨", caption: true, h44: true }));
      row2.append(iconButton("📷", { size: 44 }), iconButton("😊", { size: 44 }));
      bar.append(row2);
      y += 44 + 6;
    }
    if (o.strip) {
      // RoundsUI strip pills (36 px, caption inkInverse on the tone colour, sheen)
      const strip = at(h("div", "row", { gap: "6px" }), 0, y, W - 16, 36);
      for (const [txt, tone] of o.strip) {
        strip.append(h("div", "pill sheen", { height: "36px", padding: "0 12px", background: `var(--${tone})`, maxWidth: "260px", whiteSpace: "nowrap", overflow: "hidden" }, h("span", "emoji", null, txt)));
      }
      bar.append(strip);
    }
    body.append(bar);
  }

  // Palette (src/client/controllers/Palette.luau buildShell + layout): side panel in landscape
  // (width = breakpoint.paletteSize, from y = hudTopHeight + 60 to H - 8), bottom sheet in portrait.
  function palette(mode, fill) {
    const bp = L.breakpoint;
    let x, y, w, ph;
    if (bp.paletteDock === "bottom") {
      w = W - 16; ph = bp.paletteSize; x = 8; y = H - 8 - ph;
    } else {
      w = bp.paletteSize; const top = T.layout.hudTopHeight + 60; ph = H - (top + 8); x = W - 8 - w; y = top;
    }
    const f = at(h("div", "palette"), x, y, w, ph);
    const headerH = T.layout.paletteCollapsedHeight;
    const header = at(h("div"), 8, 0, w - 16, headerH);
    header.append(at(iconButton("▼"), 0, (headerH - 48) / 2));
    const th = at(h("div", null, { display: "flex", alignItems: "center", overflow: "hidden" }), 56, 0, w - 16 - 56, headerH);
    th.append(tabs([
      { id: "items", label: "Items", icon: "🪑" }, { id: "room", label: "Room", icon: "🧱" },
      { id: "mood", label: "Mood", icon: "💡" }, { id: "draw", label: "Draw", icon: "🖌" },
    ], mode, 48));
    header.append(th);
    f.append(header);
    const bodyH = ph - (headerH + 8);
    const b = at(h("div", null, { overflow: "hidden" }), 8, headerH, w - 16, bodyH);
    f.append(b);
    fill(b, w - 16, bodyH, bp);
    body.append(f);
    // floating thumb column: undo, redo, turn room, room name
    const col = h("div", null, { display: "flex", flexDirection: "column", gap: "8px", alignItems: "center", width: "52px" });
    for (const g of ["↶", "↷", "🔄", "✎"]) col.append(iconButton(g));
    const colH = 4 * 48 + 3 * 8;
    if (bp.paletteDock === "bottom") at(col, W - 8 - 52, H - (ph + 16) - colH, 52, colH);
    else at(col, W - (w + 16) - 52, H - 8 - colH, 52, colH);
    body.append(col);
    return { x, y, w, h: ph };
  }

  function itemsView(b, w, bh, bp) {
    // buildItemsView: search 44, category tabs 44 (+6 scroller), grid fills the rest: 1, -(44 + 50 + 12)
    const v = h("div", null, { display: "flex", flexDirection: "column", gap: "6px" });
    v.append(h("div", "search", null, h("span", "emoji", null, "🔍"), " Search items"));
    const cats = [{ id: "favorites", label: "Favourites", icon: T.glyphs.star }, { id: "recents", label: "Recent", icon: "🕘" }]
      .concat(T.palette.categories.map((c) => ({ id: c.id, label: c.label, icon: c.icon })));
    const ct = tabs(cats, "seating", 44);
    ct.style.height = "50px";
    v.append(ct);
    const gridH = bh - (44 + 50 + 12);
    const cs = Math.max(72, Math.min(120, bp.cardSize));
    const g = h("div", "grid", { gridTemplateColumns: `repeat(auto-fill, ${cs}px)`, height: px(gridH), overflow: "hidden" });
    D.paletteCards.forEach((c, i) => {
      const card = h("div", "itemcard" + (c.id === "sofa_cozy" ? " picked" : ""), { width: px(cs), height: px(cs + 22) });
      { // thumbnail (Art's render of the same Shapes spec); no tile yet -> the game's initials fallback
        const img = h("img", null, null); img.src = "assets/items/" + c.id + ".png";
        img.onerror = () => img.replaceWith(h("div", "t-title c-soft", { position: "absolute", left: 0, right: 0, top: px(cs / 2 - 14), textAlign: "center" }, c.name.split(/\s+/).slice(0, 2).map((w) => w[0]).join("").toUpperCase()));
        card.append(img);
      }
      card.append(h("div", "nm", null, c.name));
      if (c.locked) card.append(h("div", "lock emoji", null, T.glyphs.lock));
      g.append(card);
    });
    v.append(g);
    b.append(v);
  }

  // CameraBar (Toolbar.cameraBar rect from ui_data): 6 IconButtons with key badges
  function cameraBar(selected, collapsed) {
    const r = collapsed ? L.cameraBarCollapsed : L.cameraBar;
    const e = at(h("div", null, { display: "flex", gap: T.toolbar.gap + "px", flexDirection: r.direction === "vertical" ? "column" : "row" }), r.x, r.y, r.w, r.h);
    if (collapsed) {
      e.append(iconButton("🎥"));
    } else {
      for (const m of T.cameraModes) e.append(iconButton(m.icon, { badge: m.key, sel: m.id === selected }));
    }
    body.append(e);
    return r;
  }

  function modal(title, buildFn, actions, width) {
    body.append(h("div", "scrim"));
    const mw = Math.min(W - 32, width || 420);
    const p = h("div", "panel", { position: "absolute", left: "50%", top: "50%", transform: "translate(-50%,-50%)", width: px(mw), padding: "8px 16px 16px" });
    const head = h("div", "row", { height: "44px", justifyContent: "space-between" },
      h("div", "t-title", null, h("span", "emoji", null, title)),
      h("div", "emoji", { width: "44px", height: "44px", borderRadius: "999px", background: "var(--surfaceAlt)", display: "flex", alignItems: "center", justifyContent: "center", fontSize: "var(--ts-title)", fontWeight: 700, color: "var(--inkSoft)" }, "✕"));
    p.append(head);
    const c = h("div", null, { display: "flex", flexDirection: "column", gap: "12px", marginTop: "4px" });
    buildFn(c);
    if (actions) {
      const row = h("div", "row", { justifyContent: "flex-end", gap: "8px", height: "48px" });
      actions.forEach((a, i) => row.append(button(a, { style: i === actions.length - 1 ? "primary" : null })));
      c.append(row);
    }
    p.append(c);
    body.append(p);
    return p;
  }

  // ---------------------------------------------------------------- screens
  const S = {};

  S.build = () => {
    world(orient === "portrait" ? BG + "cozy_cabin_portrait.png" : ROOMS + "cozy_cabin_corner.png");
    hud({ phase: D.hud.phase, prompt: D.hud.prompt, row2: true });
    palette("items", itemsView);
    cameraBar("corner", false);
    tag("HTML mockup of the UI code over a Blender render of a real room · not an engine capture");
  };

  // Selection toolbar (SelectionBar.luau): Style.card high elevation at Toolbar.aboveDock;
  // the camera bar collapses while it is open.
  S.select = () => {
    world(orient === "portrait" ? BG + "cozy_cabin_portrait.png" : ROOMS + "cozy_cabin_corner.png");
    hud({ phase: D.hud.phase, prompt: D.hud.prompt, row2: true });
    palette("items", itemsView);
    cameraBar("corner", true);
    const r = L.selectionBar;
    const bar = at(h("div", "card high", { padding: "6px 8px", display: "flex", flexDirection: "column", gap: "4px" }), r.x, r.y, Math.min(r.w, 560), r.h);
    bar.append(h("div", "row", { gap: "6px", height: "24px" }, h("div", "pill", { background: "var(--accent)" }, "✓"), h("div", "t-label", { whiteSpace: "nowrap" }, "Cozy Sectional")));
    const row = h("div", "row", { gap: "6px", overflow: "hidden", height: "52px" });
    for (const [g, l, id] of [["✥", "Move"], ["⟳", "Rotate"], ["⧉", "Duplicate"], ["📋", "Copy"], ["📥", "Paste"], ["🎨", "Recolour all"], ["🗑", "Delete"], ["🎯", "Fine"], ["✕", "Done", "clear"]])
      row.append(iconButton(g, { primary: id === "clear" }));
    bar.append(row);
    body.append(bar);
    tag("HTML mockup of SelectionBar.luau · positions from UI/Toolbar.aboveDock");
  };

  // Painting studio (Studio:mount inside the palette's Draw tab) + wall camera with the wall picker
  S.studio = () => {
    world(orient === "portrait" ? BG + "cozy_cabin_wall_portrait.png" : BG + "cozy_cabin_wall.png");
    hud({ phase: D.hud.phase, prompt: D.hud.prompt, row2: true });
    const pal = palette("draw", (b, w, bh) => {
      const v = h("div", null, { display: "flex", flexDirection: "column", gap: "6px" });
      const strip = h("div", "row", { gap: "6px", height: "52px" });
      for (const g of ["↶", "↷", "⭐", "🧹"]) strip.append(iconButton(g));
      v.append(strip);
      v.append(h("div", "t-caption c-soft", null, "Tools"));
      const tr = h("div", "row", { gap: "6px", height: "68px", overflow: "hidden" });
      for (const t of T.studio.tools) tr.append(iconButton(t.icon, { showLabel: true, label: t.label, sel: t.id === "stamp" }));
      v.append(tr);
      v.append(h("div", "t-caption c-soft", null, "Symmetry"));
      const sr = h("div", "row", { gap: "6px", height: "68px" });
      for (const s of T.studio.symmetry) sr.append(iconButton(s.icon, { showLabel: true, label: s.label, sel: s.id === "horizontal" }));
      v.append(sr);
      v.append(h("div", "t-caption c-soft", { height: "20px" }, "Colours"));
      const sw = h("div", "grid", { gridTemplateColumns: "repeat(auto-fill, 44px)", gap: "6px" });
      const colors = D.canvasPalette; // forest_walk palette set (Canvas.paletteSet, data/decor.json)
      colors.forEach((c, i) => sw.append(h("div", "sw" + (i === 13 ? " on" : ""), { background: c })));
      v.append(sw);
      b.append(v);
    });
    // wall picker ‹ Wall n › next to the camera bar (CameraBar.layout)
    const r = cameraBar("wall", false);
    const wp = h("div", "row sheen", { gap: "4px", height: "48px", borderRadius: "999px", background: "var(--surface)", border: "1px solid var(--stroke)", padding: "0 2px" },
      iconButton("‹", { size: 44 }), h("div", "t-label", { width: "64px", textAlign: "center" }, "Wall 3"), iconButton("›", { size: 44 }));
    if (r.direction === "vertical") at(wp, r.x + r.w + T.toolbar.gap, r.y + r.h - 48);
    else at(wp, r.x, r.y - 48 - T.toolbar.gap);
    body.append(wp);
    // two-finger hint card (Studio: once per session on touch)
    const hint = h("div", "row", { gap: "10px", background: "rgba(43,33,26,.86)", borderRadius: "14px", padding: "8px 12px", width: "300px" },
      h("div", "emoji", { fontSize: "28px" }, "✌"), h("div", "t-body c-inv", null, "One finger paints. Use two fingers to move the camera."));
    at(hint, orient === "portrait" ? 45 : 140, orient === "portrait" ? 150 : 128);
    body.append(hint);
    tag("Studio.luau toolbar in the Draw tab · wall camera (CameraRig.wallPose) over a Blender render");
  };

  // Intermission vote (Lobby.luau showVote / showVariantVote): panel anchored 96 px above the bottom
  S.vote = () => {
    sky();
    hud({ phase: "Vote for a theme", prompt: "", timer: "0:12", lit: 4, urgency: "warn", row2: false });
    const portrait = orient === "portrait";
    const v = h("div", null, { position: "absolute", left: "50%", transform: "translateX(-50%)", width: px(Math.min(W - 32, 900)), bottom: "96px", display: "flex", flexDirection: "column", gap: "8px" });
    v.append(h("div", "t-heading", { height: "32px", textAlign: "center" }, D.vote.heading));
    const cards = h("div", null, { display: "flex", flexDirection: portrait ? "column" : "row", gap: "8px", justifyContent: "center" });
    D.vote.choices.forEach((c, i) => {
      const on = i === 1;
      const card = h("div", null, {
        position: "relative", background: on ? "var(--accentSoft)" : "var(--surface)", borderRadius: "var(--r-large)",
        border: on ? "3px solid var(--accent)" : "1px solid var(--stroke)", padding: "12px 16px",
        height: portrait ? "92px" : "150px", width: portrait ? "100%" : `calc(${100 / D.vote.choices.length}% - 8px)`,
      });
      card.append(h("div", "t-title", { height: "28px", paddingRight: "36px", whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }, c.title));
      card.append(h("div", "t-body c-soft", { marginTop: "4px" }, c.blurb));
      if (on) card.append(h("div", "abs t-label", { right: "16px", top: "12px", width: "28px", height: "28px", borderRadius: "14px", background: "var(--accent)", color: "var(--accentInk)", display: "flex", alignItems: "center", justifyContent: "center" }, "✓"));
      cards.append(card);
    });
    v.append(cards);
    v.append(h("div", "t-title", { height: "26px", textAlign: "center" }, D.vote.variantHeading));
    const vr = h("div", "row", { gap: "8px", justifyContent: "center", height: "74px" });
    D.vote.variants.forEach((x, i) => vr.append(iconButton(x.icon, { size: 52, showLabel: true, label: x.label, sel: i === 1, badge: i === 1 ? "✓" : null })));
    v.append(vr);
    body.append(v);
    // mode choice row (bottom -24)
    const mr = h("div", "row", { position: "absolute", left: "16px", right: "16px", bottom: "24px", height: "48px", gap: "8px", justifyContent: "center" },
      button("Competitive", { icon: "🏆", sel: true }), button("Freeplay", { icon: "🎨" }));
    body.append(mr);
    tag("HTML mockup of Lobby.luau · hub world not rendered (plain sky)");
  };

  // Briefing card (Lobby.luau) and the twist reveal card (RoundsUI.luau reveal)
  S.briefing = () => {
    sky();
    hud({ phase: "Get ready", prompt: D.briefing.title, timer: "0:05", lit: 10, urgency: "calm", row2: false });
    const b = D.briefing;
    const c = h("div", null, { position: "absolute", left: "50%", top: "50%", transform: "translate(-50%,-50%)", width: px(Math.min(W - 32, 460)), background: "var(--surface)", borderRadius: "var(--r-large)", padding: "20px", display: "flex", flexDirection: "column", gap: "10px", alignItems: "center", textAlign: "center" });
    c.append(h("div", "t-caption c-soft", { height: "20px" }, b.kicker));
    c.append(h("div", "pill", { background: `var(--${b.variantTone})` }, h("span", "emoji", null, b.variant)));
    c.append(h("div", "t-display", null, b.title));
    c.append(h("div", "t-body c-soft", null, b.blurb));
    const rules = h("div", null, { width: "100%", background: "var(--surfaceAlt)", borderRadius: "var(--r-medium)", padding: "12px", textAlign: "left" });
    rules.append(h("div", "t-body", { whiteSpace: "pre-line" }, b.rules.join("\n")));
    c.append(rules);
    body.append(c);
    tag("HTML mockup of Lobby.luau briefing card · Variants.rules for the Twist variant");
  };

  S.twist = () => {
    world(orient === "portrait" ? BG + "cozy_cabin_portrait.png" : ROOMS + "cozy_cabin_corner.png");
    hud({ phase: D.hud.phase, prompt: D.hud.prompt, row2: true, strip: [["🃏 Twist", "info"], [D.twist.strip, "accent"]] });
    body.append(h("div", "scrim", { background: "rgba(43,33,26,.5)" }));
    const card = h("div", "card high", { position: "absolute", left: "50%", top: "50%", transform: "translate(-50%,-50%)", width: "280px", height: "360px", padding: "24px", display: "flex", flexDirection: "column", gap: "12px", alignItems: "center", justifyContent: "center", textAlign: "center" });
    card.append(h("div", "t-label c-accent", null, D.twist.kicker));
    card.append(h("div", "t-heading", null, D.twist.text));
    card.append(h("div", "t-caption c-soft", null, D.twist.note));
    card.append(button(D.twist.button, { style: "primary" }));
    body.append(card);
    tag("HTML mockup of RoundsUI.luau twist reveal (card face) · data/twists.json");
  };

  // Tour presenter card (Tour.luau build): bottom card, max 520 wide
  S.tour = () => {
    world(ROOMS + (P.get("room") || "cozy_cabin_showcase") + ".png");
    hud({ phase: "Room tour", prompt: D.hud.prompt, timer: "0:09", lit: 9, urgency: "calm", row2: false });
    const t = D.tour;
    const card = h("div", null, { position: "absolute", left: "50%", bottom: "8px", transform: "translateX(-50%)", width: px(Math.min(W - 16, 520)), background: "rgba(255,253,249,.95)", borderRadius: "var(--r-large)", padding: "12px 14px", display: "flex", flexDirection: "column", gap: "6px", alignItems: "center" });
    const top = h("div", null, { position: "relative", width: "100%", height: "48px" });
    top.append(at(h("div", "t-title", { whiteSpace: "nowrap" }, t.name), 0, 0, null, 26));
    top.append(at(h("div", "t-caption c-soft", { whiteSpace: "nowrap" }, t.meta), 0, 26, null, 20));
    const rep = iconButton("⚑", { size: 44 }); rep.style.position = "absolute"; rep.style.right = "0"; rep.style.top = "0";
    top.append(rep);
    card.append(top);
    card.append(h("div", "row", { width: "100%", gap: "8px" }, h("div", "t-caption", { height: "28px", lineHeight: "28px", padding: "0 10px", borderRadius: "14px", background: "var(--secondarySoft)" }, h("span", "emoji", null, t.mood))));
    const stars = h("div", null, { display: "flex", flexDirection: "column", alignItems: "center" });
    const sr = h("div", "row", { gap: "4px" });
    for (let i = 1; i <= 5; i++) sr.append(h("div", null, { width: "54px", height: "54px", display: "flex", alignItems: "center", justifyContent: "center", fontSize: Math.floor(54 * 0.8) + "px", fontWeight: 800, color: i <= t.stars ? "var(--star)" : "var(--starEmpty)" }, i <= t.stars ? T.glyphs.star : T.glyphs.starEmpty));
    stars.append(sr, h("div", "t-caption c-soft", { height: "22px", lineHeight: "22px" }, t.starCaption));
    card.append(stars);
    const rr = h("div", "row", { gap: "10px", height: "48px", justifyContent: "center" });
    for (const k of T.tour.reactions) rr.append(iconButton(T.glyphs[k]));
    card.append(rr);
    body.append(card);
    tag("HTML mockup of Tour.luau presenter card over a Blender render (showcase camera)");
  };

  // Results (Results.luau render): frame W-16 x H-(hudTop+40), max 560, scrolling body
  S.results = () => {
    world(ROOMS + "cozy_cabin_showcase.png", "brightness(.9)");
    hud({ phase: "Results", prompt: D.hud.prompt, timer: false, row2: false });
    const R = D.results;
    const fw = Math.min(W - 16, 560), fh = H - (T.layout.hudTopHeight + 40);
    const f = h("div", null, { position: "absolute", left: "50%", transform: "translateX(-50%)", bottom: "8px", width: px(fw), height: px(fh), background: "var(--surface)", borderRadius: "var(--r-large)", overflow: "hidden" });
    const b = h("div", null, { position: "absolute", left: "12px", top: "12px", width: px(fw - 24), height: px(fh - 64), overflow: "hidden" });
    const inner = h("div", null, { display: "flex", flexDirection: "column", gap: "8px" });
    inner.append(h("div", "t-heading", { textAlign: "center" }, R.heading));
    const pod = h("div", "row", { height: "170px", gap: "8px", alignItems: "flex-end", justifyContent: "center" });
    const heights = [0, 130, 100, 80], medals = ["", "🥇", "🥈", "🥉"], ord = ["", "1st", "2nd", "3rd"];
    for (const p of R.podium) {
      const me = p.ownerUserId === 1;
      pod.append(h("div", null, { width: `calc(33.3% - 8px)`, height: px(heights[p.place]), background: me ? "var(--accentSoft)" : "var(--surfaceAlt)", borderRadius: "var(--r-medium)", padding: "6px", display: "flex", flexDirection: "column", gap: "2px", alignItems: "center", textAlign: "center" },
        h("div", "t-label", null, h("span", "emoji", null, medals[p.place]), " " + ord[p.place]),
        h("div", "t-caption c-soft", { whiteSpace: "pre-line" }, p.roomName + (me ? "\n(you!)" : ""))));
    }
    inner.append(pod);
    R.summaries.forEach((s) => inner.append(h("div", "t-caption c-soft", null, s)));
    inner.append(h("div", "t-title c-accent", null, R.placed));
    inner.append(h("div", "t-label", null, "Theme Match"));
    inner.append(h("div", "t-body", null, R.themeSummary));
    inner.append(h("div", "t-caption c-soft", null, R.notes));
    inner.append(h("div", "t-label", null, "Craft checklist"));
    inner.append(h("div", "t-body", { whiteSpace: "pre-line" }, R.craft.map((c) => `${c.ok ? T.glyphs.good : T.glyphs.bad}  ${c.label}`).join("\n")));
    inner.append(h("div", "t-label", null, R.fairJudge));
    inner.append(h("div", null, { height: "12px", borderRadius: "6px", background: "var(--surfaceSunken)", position: "relative" }, h("div", null, { position: "absolute", left: 0, top: 0, bottom: 0, width: (R.fairJudgeFill * 100) + "%", borderRadius: "6px", background: "var(--secondary)" })));
    inner.append(h("div", "t-caption c-soft", null, R.judgeTip));
    inner.append(h("div", "t-title c-good", { textAlign: "center" }, R.rewards));
    b.append(inner);
    f.append(b);
    const close = button("Close"); close.style.position = "absolute"; close.style.left = "50%"; close.style.bottom = "8px"; close.style.transform = "translateX(-50%)";
    f.append(close);
    body.append(f);
    const scroll = Number(P.get("scroll") || 0);
    if (scroll) inner.style.transform = `translateY(${-scroll}px)`;
    tag("HTML mockup of Results.luau · simulated round scored by the real PeerScore / Final / FairJudge");
  };

  // Tournament standings (RoundsUI.luau showStandings: Modal width 460, rows 40 px)
  S.standings = () => {
    world(ROOMS + "starship_cabin_corner.png");
    hud({ phase: "Results", prompt: "", timer: false, row2: false });
    const st = D.standings;
    modal(st.title, (c) => {
      const list = h("div", null, { display: "flex", flexDirection: "column", gap: "6px" });
      for (const r of st.rows) {
        const col = r.delta > 0 ? "var(--good)" : r.delta < 0 ? "var(--bad)" : "var(--inkSoft)";
        list.append(h("div", "row", { height: "40px", padding: "0 12px", borderRadius: "var(--r-medium)", background: r.me ? "var(--accentSoft)" : "var(--surfaceAlt)", border: r.me ? "2px solid var(--accent)" : "none" },
          h("div", "t-label", { width: "44px" }, r.rank), h("div", "t-body", { flex: 1 }, r.name), h("div", "t-label", { width: "120px", textAlign: "right", color: col, whiteSpace: "pre" }, r.pts)));
      }
      c.append(list);
    }, [st.action], 460);
    tag("HTML mockup of RoundsUI standings · ranks / arrows from UI/Standings on simulated points");
  };

  // "How is my room doing?" (HUD.luau showPreview) for the cozy cabin
  S.preview = () => {
    world(orient === "portrait" ? BG + "cozy_cabin_portrait.png" : ROOMS + "cozy_cabin_corner.png");
    hud({ phase: D.hud.phase, prompt: D.hud.prompt, row2: true });
    const pv = D.hud.preview;
    modal("How is my room doing?", (c) => {
      for (const r of pv.rows) {
        c.append(h("div", "row", { height: "40px", gap: "8px" },
          h("div", "t-label c-inv", { width: "28px", height: "28px", borderRadius: "14px", background: `var(--${r.glyph})`, display: "flex", alignItems: "center", justifyContent: "center" }, T.glyphs[r.glyph]),
          h("div", "t-body", { flex: 1 }, r.label), h("div", "t-body c-soft", null, `${r.pips}  ${r.level}`)));
      }
      c.append(h("div", "t-body", null, pv.tags));
      c.append(h("div", "t-body c-secondary", null, pv.tip));
    }, ["Keep building"]);
    tag("HTML mockup of HUD.luau preview · rows from UI/ThemeExplain on the room's real Theme Match");
  };

  (S[screen] || S.build)();
  document.title = "Spruce Up · " + screen;
})();
