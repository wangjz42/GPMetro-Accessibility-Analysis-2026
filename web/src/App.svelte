<script>
  import { onMount } from 'svelte';
  import * as maplibregl from 'maplibre-gl';
  import 'maplibre-gl/dist/maplibre-gl.css';
  // MapLibre 6 runs its parsing in a web worker; let Vite bundle it and tell MapLibre where it is
  import workerUrl from 'maplibre-gl/dist/maplibre-gl-worker.mjs?url';
  maplibregl.setWorkerUrl(workerUrl);

  // ---- Time slots: 5:00 AM – 11:00 PM every 30 min (minutes after midnight) ----
  const SLOTS = Array.from({ length: 37 }, (_, i) => 300 + i * 30);
  const pad = (n) => String(n).padStart(2, '0');
  const key = (m) => `acc_${pad(Math.floor(m / 60))}${pad(m % 60)}`;
  const label = (m) => {
    const h = Math.floor(m / 60);
    return `${h % 12 || 12}:${pad(m % 60)} ${h < 12 ? 'AM' : 'PM'}`;
  };
  const fmt = (n) => Math.round(n).toLocaleString();

  // Magma-like ramp, light = few jobs, dark = many jobs
  const LAND = '#d0d0d0';          // Maine background; shows wherever no block is drawn
  const WATER = '#c6dbeb';         // ocean, lakes and rivers share one color
  const COLORS = ['#fcfdbf', '#feb078', '#f1605d', '#b73779', '#721f81', '#2c115f'];
  // Square-root spacing: job access is very skewed toward downtown,
  // so this keeps suburban differences visible.
  const stops = (max) => COLORS.map((_, i) => max * (i / (COLORS.length - 1)) ** 2);

  let idx = $state(8);              // 9:00 AM
  let maxAcc = $state(1);
  let selected = $state(null);      // properties of the clicked block
  let playing = $state(false);
  let loading = $state(true);
  let loadError = $state('');
  let container;
  let map;

  const slot = $derived(SLOTS[idx]);
  const legendStops = $derived(stops(maxAcc));

  const fillExpr = (k, max) => [
    'interpolate', ['linear'], ['to-number', ['get', k], 0],
    ...stops(max).flatMap((s, i) => [s, COLORS[i]])
  ];

  // Day profile for the selected block (small line chart)
  const W = 260, H = 70;
  const profile = $derived.by(() => {
    if (!selected) return null;
    const vals = SLOTS.map((m) => Number(selected[key(m)] ?? 0));
    const ymax = Math.max(1, ...vals);
    const x = (i) => (i / (SLOTS.length - 1)) * W;
    const y = (v) => H - (v / ymax) * (H - 6) - 3;
    return {
      path: vals.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join(''),
      peak: Math.max(...vals),
      peakAt: SLOTS[vals.indexOf(Math.max(...vals))],
      cx: x(idx),
      cy: y(vals[idx])
    };
  });

  onMount(() => {
    let alive = true;

    (async () => {
      const base = import.meta.env.BASE_URL;
      let data;
      try {
        const res = await fetch(`${base}data/access.geojson`);
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        data = await res.json();   // fails if the dev server returned index.html instead
      } catch (err) {
        loadError = 'Could not load data/access.geojson. Run export_web.R in R first — it creates web/public/data/access.geojson.';
        console.error(err);
        return;
      }
      if (!alive) return;
      // Plain loop: spreading ~200k values into Math.max() can overflow the call stack
      let mx = 1;
      for (const f of data.features)
        for (const m of SLOTS) mx = Math.max(mx, Number(f.properties[key(m)] ?? 0));
      maxAcc = mx;

      map = new maplibregl.Map({
        container,
        style: {
          version: 8,
          sources: {},
          layers: [{ id: 'water', type: 'background', paint: { 'background-color': WATER } }]
        },
        bounds: [[-70.75, 43.55], [-69.65, 44.15]],
        fitBoundsOptions: { padding: 10 },
        attributionControl: false
      });
      map.addControl(new maplibregl.NavigationControl({ showCompass: false }), 'top-left');

      map.on('load', () => {
        map.addSource('maine', { type: 'geojson', data: `${base}data/maine.geojson` });
        map.addSource('bg', { type: 'geojson', data, promoteId: 'GEOID' });
        map.addSource('lakes', { type: 'geojson', data: `${base}data/lakes.geojson` });
        map.addSource('routes', { type: 'geojson', data: `${base}data/routes.geojson` });
        map.addSource('rivers', { type: 'geojson', data: `${base}data/rivers.geojson` });

        map.addLayer({ id: 'maine', type: 'fill', source: 'maine',
          paint: { 'fill-color': LAND } });
        map.addLayer({ id: 'maine-lines', type: 'line', source: 'maine',
          paint: { 'line-color': '#ffffff', 'line-width': 0.8 } });
        map.addLayer({ id: 'access', type: 'fill', source: 'bg',
          paint: { 'fill-color': fillExpr(key(SLOTS[idx]), maxAcc), 'fill-opacity': 0.92 } });
        map.addLayer({ id: 'access-lines', type: 'line', source: 'bg',
          // Block outlines fade in only once zoomed in, so the regional view isn't busy
          paint: { 'line-color': '#ffffff',
                   'line-opacity': ['interpolate', ['linear'], ['zoom'], 10, 0, 12, 0.3, 15, 0.5],
                   'line-width': ['interpolate', ['linear'], ['zoom'], 11, 0.2, 15, 1] } });
        // Soft white wash over blocks where the bus adds nothing over walking
        // (a plain fill scales smoothly when zooming, unlike a pattern)
        map.addLayer({ id: 'nobus', type: 'fill', source: 'bg',
          filter: ['==', ['to-number', ['get', 'no_bus'], 0], 1],
          paint: { 'fill-color': '#ffffff', 'fill-opacity': 0.45 } });
        // Water drawn on top of blocks so lakes and rivers read clearly
        map.addLayer({ id: 'lakes', type: 'fill', source: 'lakes',
          paint: { 'fill-color': WATER } });
        map.addLayer({ id: 'rivers', type: 'line', source: 'rivers',
          layout: { 'line-cap': 'round', 'line-join': 'round' },
          // Soft, thin lines: visible as landmarks without competing with the colors
          paint: { 'line-color': '#9fbfd8', 'line-opacity': 0.55,
                   'line-width': ['interpolate', ['linear'], ['zoom'], 8, 0.5, 11, 1, 14, 2.5] } });
        // Bus routes: faint dark line with a soft light casing, so it reads on
        // both the pale and the dark ends of the color ramp without dominating
        map.addLayer({ id: 'routes-casing', type: 'line', source: 'routes',
          layout: { 'line-cap': 'round', 'line-join': 'round' },
          paint: { 'line-color': '#ffffff', 'line-opacity': 0.25,
                   'line-width': ['interpolate', ['linear'], ['zoom'], 8, 1.2, 12, 2.6, 15, 4.5] } });
        map.addLayer({ id: 'routes', type: 'line', source: 'routes',
          layout: { 'line-cap': 'round', 'line-join': 'round' },
          paint: { 'line-color': '#2b2d42', 'line-opacity': 0.4,
                   'line-width': ['interpolate', ['linear'], ['zoom'], 8, 0.5, 12, 1.1, 15, 2] } });
        map.addLayer({ id: 'selected', type: 'line', source: 'bg',
          filter: ['==', ['get', 'GEOID'], ''],
          paint: { 'line-color': '#00b4d8', 'line-width': 3 } });

        map.on('click', (e) => {
          const f = map.queryRenderedFeatures(e.point, { layers: ['access'] })[0];
          selected = f ? f.properties : null;
          map.setFilter('selected', ['==', ['get', 'GEOID'], f ? f.properties.GEOID : '']);
        });
        map.on('mouseenter', 'access', () => (map.getCanvas().style.cursor = 'pointer'));
        map.on('mouseleave', 'access', () => (map.getCanvas().style.cursor = ''));

        loading = false;
      });
    })();

    return () => { alive = false; map?.remove(); };
  });

  // Re-color the map whenever the slider moves
  $effect(() => {
    const expr = fillExpr(key(slot), maxAcc);
    if (!loading && map?.getLayer('access')) map.setPaintProperty('access', 'fill-color', expr);
  });

  // Play / pause animation through the day
  $effect(() => {
    if (!playing) return;
    const t = setInterval(() => (idx = (idx + 1) % SLOTS.length), 700);
    return () => clearInterval(t);
  });

  function clearSelection() {
    selected = null;
    map?.setFilter('selected', ['==', ['get', 'GEOID'], '']);
  }
</script>

<main>
  <header>
    <h1>Jobs reachable by Greater Portland Metro bus in Cumberland and Sagadahoc Counties</h1>
    <p>Walk + bus, Monday departures · populated census blocks ·
      jobs weighted by travel time (logistic decay, median 45 min)</p>
  </header>

  <div class="map-wrap">
    <div class="map" bind:this={container}></div>
    {#if loadError}<div class="loading error">{loadError}</div>
    {:else if loading}<div class="loading">Loading map…</div>{/if}

    {#if selected && profile}
      <aside class="panel">
        <button class="close" onclick={clearSelection} aria-label="Close">×</button>
        <div class="eyebrow">Census block {selected.GEOID} · {selected.county} · pop. {fmt(selected.pop ?? 0)}</div>
        <div class="big">{fmt(selected[key(slot)] ?? 0)}</div>
        <div class="sub">jobs reachable leaving at <strong>{label(slot)}</strong></div>

        {#if Number(selected.no_bus) === 1}
          <div class="badge">No GP Metro service — walk-only access, the same all day</div>
        {:else}
          <div class="gain">
            Bus adds <strong>+{fmt(Math.max(0, Number(selected[key(slot)] ?? 0) - Number(selected.acc_walk ?? 0)))}</strong>
            jobs over walking alone ({fmt(selected.acc_walk ?? 0)})
          </div>
        {/if}

        <svg viewBox="0 0 {W} {H}" width="100%" role="img" aria-label="Accessibility through the day">
          <line x1={profile.cx} x2={profile.cx} y1="0" y2={H} class="cursor" />
          <path d={profile.path} class="line" />
          <circle cx={profile.cx} cy={profile.cy} r="4" class="dot" />
        </svg>
        <div class="axis"><span>5 AM</span><span>12 PM</span><span>11 PM</span></div>
        <div class="sub">Peak: {fmt(profile.peak)} jobs at {label(profile.peakAt)}</div>
      </aside>
    {:else if !loading}
      <div class="hint">Zoom in and click a block for details</div>
    {/if}
  </div>

  <section class="controls">
    <div class="row">
      <button class="play" onclick={() => (playing = !playing)} aria-label={playing ? 'Pause' : 'Play'}>
        {playing ? '❚❚' : '▶'}
      </button>
      <div class="time">{label(slot)}</div>
      <div class="window">departures {label(slot)}–{label(slot + 29)}</div>
    </div>

    <input type="range" min="0" max={SLOTS.length - 1} step="1" bind:value={idx}
           aria-label="Departure time" />
    <div class="ticks">
      {#each SLOTS as m, i}
        <span class:major={m % 180 === 0}>{m % 180 === 0 ? label(m).replace(':00', '') : ''}</span>
      {/each}
    </div>

    <div class="legend">
      <div class="bar" style="background: linear-gradient(to right, {COLORS.join(',')})"></div>
      <div class="legend-labels">
        {#each legendStops as s, i}
          <span style="left: {(i / (COLORS.length - 1)) * 100}%">{fmt(s)}</span>
        {/each}
      </div>
      <div class="legend-title">Accessible jobs (decay-weighted)</div>
      <div class="legend-key"><span class="swatch route"></span>GP Metro bus routes</div>
      <div class="legend-key"><span class="swatch wash"></span>No GP Metro service (walk-only access, faded)</div>
      <div class="legend-key"><span class="swatch" style="background: {LAND}"></span>No residents, or no jobs reachable at any time of day</div>
    </div>
  </section>

  <footer>Data: GP Metro GTFS · OpenStreetMap · LEHD LODES WAC 2023 · US Census 2020 blocks · routing with r5r · blocks with no residents or no reachable jobs are not shown</footer>
</main>

<style>
  :global(html, body) {
    margin: 0;
    background: #fafafa;
    color: #1f2328;
    font-family: system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif;
  }
  main { max-width: 1100px; margin: 0 auto; padding: 16px; box-sizing: border-box; }
  header h1 { font-size: 1.35rem; margin: 0 0 4px; }
  header p { margin: 0 0 12px; color: #59636e; font-size: 0.85rem; }

  .map-wrap { position: relative; }
  .map { height: 68vh; min-height: 380px; border-radius: 10px; overflow: hidden;
         border: 1px solid #e1e4e8; }
  .loading, .hint {
    position: absolute; left: 50%; transform: translateX(-50%);
    background: #fff; border-radius: 999px; padding: 6px 14px;
    font-size: 0.8rem; color: #59636e; box-shadow: 0 1px 4px #0002;
  }
  .loading { top: 45%; }
  .error { color: #b42318; border-radius: 8px; max-width: 80%; text-align: center; }
  .hint { bottom: 12px; }

  .panel {
    position: absolute; top: 10px; right: 10px; width: 280px; max-width: calc(100% - 70px);
    background: #fff; border-radius: 10px; padding: 14px 16px 12px;
    box-shadow: 0 2px 12px #0002; box-sizing: border-box;
  }
  .close { position: absolute; top: 6px; right: 8px; border: 0; background: none;
           font-size: 1.3rem; color: #8b949e; cursor: pointer; }
  .eyebrow { font-size: 0.72rem; color: #59636e; padding-right: 18px; }
  .big { font-size: 2rem; font-weight: 700; font-variant-numeric: tabular-nums; margin-top: 4px; }
  .sub { font-size: 0.8rem; color: #59636e; margin-bottom: 8px; }
  svg { display: block; margin-top: 6px; overflow: visible; }
  .line { fill: none; stroke: #b73779; stroke-width: 2; }
  .dot { fill: #b73779; stroke: #fff; stroke-width: 2; }
  .cursor { stroke: #d0d7de; stroke-dasharray: 3 3; }
  .axis { display: flex; justify-content: space-between; font-size: 0.68rem; color: #8b949e;
          margin-bottom: 6px; }

  .controls { margin-top: 14px; }
  .row { display: flex; align-items: baseline; gap: 12px; margin-bottom: 4px; }
  .play { width: 34px; height: 34px; border-radius: 50%; border: 1px solid #d0d7de;
          background: #fff; cursor: pointer; font-size: 0.8rem; align-self: center; }
  .time { font-size: 1.5rem; font-weight: 700; font-variant-numeric: tabular-nums; }
  .window { font-size: 0.8rem; color: #59636e; }

  input[type='range'] { width: 100%; accent-color: #b73779; margin: 6px 0 0; }
  .ticks { display: flex; justify-content: space-between; font-size: 0.68rem; color: #8b949e;
           padding: 0 6px; }
  .ticks span { width: 0; display: flex; justify-content: center; white-space: nowrap; }
  .ticks span.major::before { content: ''; }

  .legend { margin-top: 16px; max-width: 420px; }
  .bar { height: 10px; border-radius: 3px; }
  .legend-labels { position: relative; height: 16px; font-size: 0.68rem; color: #59636e; }
  .legend-labels span { position: absolute; transform: translateX(-50%); top: 2px; white-space: nowrap; }
  .legend-labels span:first-child { transform: none; }
  .legend-labels span:last-child { transform: translateX(-100%); }
  .legend-title { font-size: 0.75rem; color: #59636e; margin-top: 2px; }

  .badge { font-size: 0.75rem; background: #f3f4f6; color: #444c56; border-radius: 6px;
           padding: 6px 8px; margin: 2px 0 6px; }
  .gain { font-size: 0.8rem; color: #444c56; margin: 2px 0 6px; }
  .legend-key { display: flex; align-items: center; gap: 8px; font-size: 0.75rem;
                color: #59636e; margin-top: 8px; }
  .swatch { width: 22px; height: 12px; border-radius: 2px; border: 1px solid #d0d7de; flex: none; }
  .swatch.route { border: 0; background: linear-gradient(transparent 4px, #fff8 4px, #fff8 5px,
                  #2b2d4299 5px, #2b2d4299 7px, #fff8 7px, #fff8 8px, transparent 8px); }
  /* ramp colors seen through the 45% white wash */
  .swatch.wash { background: linear-gradient(to right, #fdfedc, #fed4b5, #f7a8a6, #d791b5, #b184ba, #8b7ca7); }

  footer { margin-top: 18px; font-size: 0.7rem; color: #8b949e; }

  @media (max-width: 600px) {
    .map { height: 58vh; }
    .panel { top: auto; bottom: 10px; right: 10px; left: 10px; width: auto; max-width: none; }
    .hint { display: none; }
  }
</style>
