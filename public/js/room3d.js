/* The Ludus in 2.5D, drawn with three.js (owner decisions, 17 November and 2 December).
 *
 * A fixed isometric camera looks at a monochrome voxel ludus: the barracks along the back wall, every
 * agent's station, the colonnade with its torches, the sand yard with training posts and the well.
 * room3d_models.js builds every voxel; ludus_life.js decides where each gladiator is and what he does
 * from his agent's real state; this file only draws them, lit by one key light with real shadows.
 * Furniture is drawn once per layout; each gladiator keeps his own meshes per pose, moved every frame.
 * The Nim app owns the state and calls update() when it changes. Without WebGL the app keeps the 2D
 * world (supported() is false); with reduced motion everyone is drawn still at his destination.
 */
(function (root) {
  "use strict";

  const models = root.AgenticRoomModels;
  const life = root.AgenticLudusLife;
  const THEMES = {
    dark: {floor: "#4e4e4e", sand: "#6a6a6a", wall: "#707070", ambient: 0.55, key: 2.3},
    light: {floor: "#bdbdbd", sand: "#d4d4d4", wall: "#9a9a9a", ambient: 0.75, key: 1.7},
  };
  const OWNER_SPEED = 145;  // voxels per second: one tile per Nim walk step (140 ms)
  const FIRE_MS = 260;      // the flames flicker at this pace
  const SEED = 20261202;
  const POSE_CACHE = 48;    // poses kept per gladiator before his cache is trimmed
  const MIN_FRAME_MS = 40;  // at most 25 drawings a second: smooth for voxels, light on the machine
  const MAX_FRAME_MS = 1000; // however slow the machine, the ludus still moves once a second
  const BUSY_SHARE = 4;      // a drawing may take at most a quarter of the page's time

  // Asked on every redraw. Each probe would open a WebGL context, and past the browser's limit (about
  // sixteen) it drops the oldest: the world's own, which then goes blank. So the page asks once.
  let support = null;
  function supported() {
    if (support !== null) return support;
    try {
      const canvas = document.createElement("canvas");
      const context = root.THREE && models && life ? (canvas.getContext("webgl2") || canvas.getContext("webgl")) : null;
      support = Boolean(context);
      const lose = context && context.getExtension("WEBGL_lose_context");
      if (lose) lose.loseContext();
    } catch (error) {
      support = false;
    }
    return support;
  }

  function create(host, options) {
    const THREE = root.THREE;
    const theme = THEMES[options && options.dark === false ? "light" : "dark"];
    const renderer = new THREE.WebGLRenderer({antialias: true, alpha: true, preserveDrawingBuffer: true});
    renderer.setPixelRatio(Math.min(2, root.devicePixelRatio || 1));
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFShadowMap;
    renderer.domElement.className = "room3d-canvas";
    renderer.domElement.setAttribute("role", "img");
    host.appendChild(renderer.domElement);

    const scene = new THREE.Scene();
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, -1000, 1000);
    scene.add(new THREE.AmbientLight(0xffffff, theme.ambient));
    // The key light comes from behind the left wall, so shadows fall toward the viewer's right.
    const sun = new THREE.DirectionalLight(0xffffff, theme.key);
    sun.castShadow = true;
    sun.shadow.mapSize.set(2048, 2048);
    sun.shadow.bias = -0.0004;
    sun.shadow.normalBias = 0.02;
    scene.add(sun);
    scene.add(sun.target);

    const cube = new THREE.BoxGeometry(1, 1, 1);
    const materials = new Map();
    function material(tone, unlit) {
      // Fire, thought dots and sleep marks give light: they keep their tone in shadow.
      const key = (unlit ? "u" : "l") + tone;
      if (!materials.has(key)) {
        materials.set(key, unlit ? new THREE.MeshBasicMaterial({color: tone}) : new THREE.MeshLambertMaterial({color: tone}));
      }
      return materials.get(key);
    }

    const matrix = new THREE.Matrix4();
    function meshes(objects, shadows) {
      // One instanced mesh per tone and lighting across the objects: a few draw calls per group.
      const group = new THREE.Group();
      const batches = new Map();
      for (const object of objects) {
        for (const voxel of object.voxels) {
          const unlit = models.UNLIT_PARTS.includes(voxel[4]);
          const key = (unlit ? "u" : "l") + voxel[3];
          if (!batches.has(key)) batches.set(key, {tone: voxel[3], unlit, voxels: []});
          batches.get(key).voxels.push(voxel);
        }
      }
      for (const batch of batches.values()) {
        const mesh = new THREE.InstancedMesh(cube, material(batch.tone, batch.unlit), batch.voxels.length);
        batch.voxels.forEach(([x, y, z], index) => {
          matrix.makeTranslation(x + 0.5, y + 0.5, z + 0.5);
          mesh.setMatrixAt(index, matrix);
        });
        mesh.castShadow = shadows !== false && !batch.unlit;
        mesh.receiveShadow = !batch.unlit;
        group.add(mesh);
      }
      return group;
    }

    function dispose(group) {
      // Instanced meshes share the cube and the cached materials; the floor and walls own theirs.
      for (const child of [...group.children]) {
        if (child.isInstancedMesh) child.dispose();
        else if (child.isGroup) dispose(child);
        else {
          if (child.geometry) child.geometry.dispose();
          if (child.material) child.material.dispose();
        }
        group.remove(child);
      }
    }

    const statics = new THREE.Group();
    const flames = new THREE.Group();
    const figures = new THREE.Group();
    const marks = new THREE.Group();
    for (const group of [statics, flames, figures, marks]) scene.add(group);

    let world = models.worldLayout([], 1);
    let sim = null;
    let staticsKey = "";
    let seatsKey = "";
    let lastOwnerKey = "";
    let you = null;           // where the Nim walk puts the owner: {tile, walking, open}
    let ownerAt = null;       // where he is drawn, moving smoothly toward his tile
    let ownerFacing = "north";
    let ownerGroup = null;
    let ownerShown = "";
    let ringGroup = null;
    let openGroup = null;
    let openKey = "";
    let fireKey = "";
    const fireCache = new Map();   // the two flicker frames of the current fires
    let shown = "";
    let running = false;
    let raf = 0;
    let lastTime = 0;
    const poseCache = new Map();   // agent -> Map(pose key -> group)
    const onStage = new Map();     // agent -> the group drawn for him now
    const ownerCache = new Map();

    const now = () => (root.performance ? root.performance.now() : 0);
    const centre = tile => ({x: tile.x * models.TILE + models.TILE / 2, z: tile.y * models.TILE + models.TILE / 2});

    function plane(width, depth, color, x, y, z) {
      const mesh = new THREE.Mesh(new THREE.PlaneGeometry(width, depth), new THREE.MeshLambertMaterial({color}));
      mesh.rotation.x = -Math.PI / 2;
      mesh.position.set(x, y, z);
      mesh.receiveShadow = true;
      return mesh;
    }

    function clearFires() {
      flames.clear();
      for (const group of fireCache.values()) dispose(group);
      fireCache.clear();
      fireKey = "";
    }

    function drawStatics() {
      dispose(statics);
      clearFires();
      const width = world.floor.width, depth = world.floor.depth;
      statics.add(plane(width, depth, theme.floor, width / 2, 0, depth / 2));
      // The sand yard: a lighter strip across the front, where the posts stand and the pairs spar.
      statics.add(plane(width, models.TILE, theme.sand, width / 2, 0.02, world.yard * models.TILE + models.TILE / 2));
      // The back wall behind the barracks and the left wall behind the colonnade.
      for (const [w, d, x, z] of [[width + 1, 1, width / 2 - 0.5, -0.5], [1, depth, -0.5, depth / 2]]) {
        const wall = new THREE.Mesh(new THREE.BoxGeometry(w, 18, d), new THREE.MeshLambertMaterial({color: theme.wall}));
        wall.position.set(x, 9, z);
        wall.receiveShadow = true;
        statics.add(wall);
      }
      statics.add(meshes(models.furniture(world)));
    }

    function drawFlames(time) {
      // Each awake agent's station fire and the colonnade's torches, flickering between two frames
      // (both kept, so a flicker never rebuilds anything).
      const awake = new Set(world.seats.filter(seat => seat.state !== "sleeping").map(seat => seat.agent));
      const names = [...awake].sort().join(",");
      const flicker = running ? Math.floor(time / FIRE_MS) % 2 : 0;
      const key = `${flicker}|${names}`;
      if (key === fireKey) return false;
      if (!fireKey.endsWith(`|${names}`)) clearFires();
      fireKey = key;
      if (!fireCache.has(key)) fireCache.set(key, meshes(models.fires(world, awake, flicker), false));
      flames.clear();
      flames.add(fireCache.get(key));
      return true;
    }

    function poseGroup(figure) {
      let cached = poseCache.get(figure.agent);
      if (!cached) poseCache.set(figure.agent, cached = new Map());
      const key = `${figure.type}|${figure.pose}|${figure.frame}|${figure.facing}`;
      if (!cached.has(key)) {
        if (cached.size >= POSE_CACHE) {
          for (const [old, group] of cached) if (group !== onStage.get(figure.agent)) { dispose(group); cached.delete(old); }
        }
        const model = models.gladiator(figure.type, figure.pose, figure.frame);
        // A sleeper lies along his cot as drawn; everyone else turns the way he faces.
        cached.set(key, meshes([figure.pose === "sleep" ? model : models.face(model, figure.facing)]));
      }
      return cached.get(key);
    }

    function drawFigures(time) {
      if (!sim) return false;
      const drawn = sim.at(time);
      const signature = [];
      for (const figure of drawn) {
        const group = poseGroup(figure);
        if (onStage.get(figure.agent) !== group) {
          if (onStage.has(figure.agent)) figures.remove(onStage.get(figure.agent));
          figures.add(group);
          onStage.set(figure.agent, group);
        }
        // Drawn on whole voxels, like everything else in the ludus.
        const anchor = figure.pose === "sleep" ? {x: 0, z: 0} : models.figureAnchor(figure.facing);
        const x = Math.round(figure.x - anchor.x), y = Math.round(figure.y), z = Math.round(figure.z - anchor.z);
        group.position.set(x, y, z);
        signature.push(`${figure.agent}:${figure.pose}:${figure.frame}:${figure.facing}:${x},${y},${z}`);
      }
      for (const [agent, group] of onStage) {
        if (!drawn.some(figure => figure.agent === agent)) { figures.remove(group); onStage.delete(agent); }
      }
      // What is drawn, for the browser tests (display state only).
      host.__ludusFigures = drawn.map(({agent, pose, facing, x, z}) => ({agent, pose, facing, x, z}));
      const text = signature.join("|");
      if (text === shown) return false;
      shown = text;
      return true;
    }

    function ring(size, dashed, skip) {
      // A pale outline on the floor: solid around the owner, dashed around an open agent's station.
      const voxels = [];
      for (let x = 0; x < size; x++) {
        for (let z = 0; z < size; z++) {
          const edge = x === 0 || z === 0 || x === size - 1 || z === size - 1;
          if (edge && (!dashed || (x + z) % 4 < 2) && !(skip && skip.has(`${x},${z}`))) {
            voxels.push([x, 0, z, models.TONES[4], "ring"]);
          }
        }
      }
      return {voxels};
    }

    function drawOwner(time, elapsed) {
      // The lanista walks smoothly from tile to tile behind the Nim walk; still, he is simply there.
      if (!you) {
        if (ownerGroup) { marks.remove(ownerGroup); ownerGroup = null; }
        if (ringGroup) ringGroup.visible = false;
        ownerAt = null;
        const changed = ownerShown !== "";
        ownerShown = "";
        return changed;
      }
      const target = centre(you.tile);
      if (!ownerAt || !running) ownerAt = {...target};
      const dx = target.x - ownerAt.x, dz = target.z - ownerAt.z;
      const distance = Math.hypot(dx, dz);
      const reach = OWNER_SPEED * elapsed / 1000;
      if (distance > 0.01) {
        ownerFacing = Math.abs(dx) >= Math.abs(dz) ? (dx > 0 ? "east" : "west") : (dz > 0 ? "south" : "north");
        ownerAt = distance <= reach ? {...target} : {x: ownerAt.x + dx * reach / distance, z: ownerAt.z + dz * reach / distance};
      }
      const moving = Math.hypot(target.x - ownerAt.x, target.z - ownerAt.z) > 0.01 || Boolean(you.walking);
      const step = running && moving ? Math.floor(time / 150) % 4 : 0;
      const key = `${step}|${moving}|${ownerFacing}`;
      if (!ownerCache.has(key)) ownerCache.set(key, meshes([models.face(models.owner(step, moving), ownerFacing)]));
      const group = ownerCache.get(key);
      if (group !== ownerGroup) {
        if (ownerGroup) marks.remove(ownerGroup);
        marks.add(group);
        ownerGroup = group;
      }
      const anchor = models.figureAnchor(ownerFacing);
      const drawnX = Math.round(ownerAt.x - anchor.x), drawnZ = Math.round(ownerAt.z - anchor.z);
      group.position.set(drawnX, 0, drawnZ);
      if (!ringGroup) {
        ringGroup = meshes([ring(models.TILE - 6, false)], false);
        marks.add(ringGroup);
      }
      ringGroup.visible = true;
      ringGroup.position.set(Math.round(ownerAt.x - (models.TILE - 6) / 2), 0, Math.round(ownerAt.z - (models.TILE - 6) / 2));
      const signature = `${key}|${drawnX},${drawnZ}`;
      const changed = signature !== ownerShown;
      ownerShown = signature;
      return changed;
    }

    function drawOpen() {
      // The open agent's station gets a dashed ring on the floor cells its furniture leaves free.
      const open = you && you.open ? world.stations.find(station => station.agent === you.open) : null;
      const key = open ? `${open.agent}@${open.tile.x},${open.tile.y}` : "";
      if (key === openKey) return false;
      openKey = key;
      if (openGroup) { marks.remove(openGroup); dispose(openGroup); openGroup = null; }
      if (open) {
        const taken = new Set(models.station(open.kind, true, 0).voxels.filter(([, y]) => y === 0).map(([x, , z]) => `${x},${z}`));
        openGroup = meshes([ring(models.TILE, true, taken)], false);
        openGroup.position.set(open.tile.x * models.TILE, 0, open.tile.y * models.TILE);
        marks.add(openGroup);
      }
      return true;
    }

    function fitCamera() {
      const width = world.floor.width, depth = world.floor.depth;
      const middle = new THREE.Vector3(width / 2, 6, depth / 2);
      // The classic isometric view: 45 degrees around, about 35 degrees down.
      camera.position.set(middle.x + 200, middle.y + 163, middle.z + 200);
      camera.lookAt(middle);
      camera.updateMatrixWorld();
      const corners = [];
      for (const x of [0, width]) for (const y of [0, 20]) for (const z of [0, depth]) corners.push(new THREE.Vector3(x, y, z));
      let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
      for (const corner of corners) {
        corner.applyMatrix4(camera.matrixWorldInverse);
        minX = Math.min(minX, corner.x); maxX = Math.max(maxX, corner.x);
        minY = Math.min(minY, corner.y); maxY = Math.max(maxY, corner.y);
      }
      const aspect = Math.max(1, host.clientWidth) / Math.max(1, host.clientHeight);
      let halfWidth = (maxX - minX) / 2 * 1.04, halfHeight = (maxY - minY) / 2 * 1.04;
      if (halfWidth / halfHeight > aspect) halfHeight = halfWidth / aspect; else halfWidth = halfHeight * aspect;
      const midX = (minX + maxX) / 2, midY = (minY + maxY) / 2;
      Object.assign(camera, {left: midX - halfWidth, right: midX + halfWidth, top: midY + halfHeight, bottom: midY - halfHeight});
      camera.updateProjectionMatrix();
      sun.target.position.copy(middle);
      sun.position.set(middle.x - 90, middle.y + 150, middle.z + 25);
      const reach = Math.max(width, depth);
      Object.assign(sun.shadow.camera, {left: -reach, right: reach, top: reach, bottom: -reach, near: 1, far: 600});
      sun.shadow.camera.updateProjectionMatrix();
    }

    function screenOf(x, y, z) {
      const point = new THREE.Vector3(x, y, z).project(camera);
      return {left: (point.x + 1) / 2 * host.clientWidth, top: (1 - point.y) / 2 * host.clientHeight};
    }

    function placeHotspots() {
      // Each station button (and the owner's marker) sits over its drawing, so a click, a hover or the
      // keyboard focus lands on what the eye sees. The floor layer is the host's next sibling.
      const layer = host.parentElement && host.parentElement.querySelector(".world-floor");
      if (!layer) return;
      const tile = models.TILE;
      const place = (node, x, z) => {
        const corners = [screenOf(x, 0, z), screenOf(x + tile, 0, z), screenOf(x, 0, z + tile),
                         screenOf(x + tile, 0, z + tile), screenOf(x + tile / 2, 16, z + tile / 2)];
        const left = Math.min(...corners.map(c => c.left)), right = Math.max(...corners.map(c => c.left));
        const top = Math.min(...corners.map(c => c.top)), bottom = Math.max(...corners.map(c => c.top));
        node.style.setProperty("--hotspot-left", left.toFixed(1) + "px");
        node.style.setProperty("--hotspot-top", top.toFixed(1) + "px");
        node.style.setProperty("--hotspot-width", (right - left).toFixed(1) + "px");
        node.style.setProperty("--hotspot-height", (bottom - top).toFixed(1) + "px");
      };
      for (const station of world.stations) {
        const node = layer.querySelector(`.world-station[data-agent="${CSS.escape(station.agent)}"]`);
        if (node) place(node, station.tile.x * tile, station.tile.y * tile);
      }
      const mine = layer.querySelector(".world-owner");
      if (mine && you) place(mine, you.tile.x * tile, you.tile.y * tile);
    }

    function render() {
      renderer.render(scene, camera);
      placeHotspots();
      host.__room3dFrames = (host.__room3dFrames || 0) + 1;
    }

    function frame(time, elapsed) {
      // Every part runs every frame (no short-circuit): each reports whether it changed the picture.
      const changes = [drawFlames(time), drawFigures(time), drawOwner(time, elapsed), drawOpen()];
      return changes.some(Boolean);
    }

    function redraw() {
      renderer.setSize(Math.max(1, host.clientWidth), Math.max(1, host.clientHeight), false);
      fitCamera();
      const time = now();
      frame(time, 0);
      lastTime = time;
      render();
    }

    // How long a drawing holds up the page, measured, sets how often the ludus is drawn. With software
    // WebGL each drawing blocks the page for a quarter of a second until its pixels are read back; drawn
    // every frame, the page froze and the docked chat lost a send (3 December). A real GPU keeps 25 a
    // second.
    let interval = MIN_FRAME_MS;
    let cost = 0;
    let drewAt = 0;

    function tick(time) {
      if (!running) return;
      raf = root.requestAnimationFrame(tick);
      const started = now();
      if (drewAt) {
        // The first tick after a drawing comes late by what the drawing cost the page (capped: a tab
        // that was hidden comes back late without being slow).
        const late = Math.min(400, Math.max(0, started - drewAt - 17));
        cost = cost ? cost * 0.6 + late * 0.4 : late;
        interval = Math.min(MAX_FRAME_MS, Math.max(MIN_FRAME_MS, cost * BUSY_SHARE));
        drewAt = 0;
      }
      if (time - lastTime < interval) return;
      const elapsed = Math.min(MAX_FRAME_MS, Math.max(0, time - lastTime));
      lastTime = time;
      if (frame(time, elapsed)) {
        render();
        drewAt = started;
      }
      host.__room3dInterval = Math.round(interval);
    }

    const observer = typeof root.ResizeObserver === "function" ? new root.ResizeObserver(() => redraw()) : null;
    if (observer) observer.observe(host);

    function tileAtPoint(clientX, clientY) {
      // The floor tile under a point of the canvas, or null: a click on the world walks there.
      const box = renderer.domElement.getBoundingClientRect();
      if (!box.width || !box.height) return null;
      const ndc = new THREE.Vector3(((clientX - box.left) / box.width) * 2 - 1, -((clientY - box.top) / box.height) * 2 + 1, -1);
      const origin = ndc.clone().unproject(camera);
      const direction = new THREE.Vector3();
      camera.getWorldDirection(direction);
      if (Math.abs(direction.y) < 1e-6) return null;
      const point = origin.add(direction.multiplyScalar(-origin.y / direction.y));
      return models.tileAt(world, point.x, point.z);
    }

    function setOwner(owner) {
      you = owner && owner.tile ? owner : null;
      host.dataset.open = you && you.open ? you.open : "";
    }

    return {
      update(seats, columns, label, owner) {
        // Called on every app redraw (about once a second, and on every keystroke): the furniture is
        // rebuilt only for a new roster, a gladiator sets off only when his agent's state changes, and
        // nothing is drawn when nothing changed. Under software WebGL a drawing blocks the page (live,
        // 3 December: five full drawings while the owner typed two letters).
        const list = Array.isArray(seats) ? seats : [];
        const key = `${columns}|${list.map(seat => seat.agent).join(",")}`;
        const states = JSON.stringify(list.map(seat => [seat.agent, seat.state, seat.visiting]));
        const ownerKey = JSON.stringify(owner && owner.tile ? owner : null);
        renderer.domElement.setAttribute("aria-label", label || "The agents' ludus");
        if (sim && key === staticsKey && states === seatsKey && ownerKey === lastOwnerKey) return;
        world = models.worldLayout(list, columns || 4);
        // A new roster changes the floor: the camera is fitted again at once.
        const refit = !sim || key !== staticsKey;
        if (key !== staticsKey) { staticsKey = key; openKey = "-"; drawStatics(); }
        if (!sim) sim = life.create(world, {seed: SEED, still: !running});
        else if (states !== seatsKey) sim.update(world);
        seatsKey = states;
        lastOwnerKey = ownerKey;
        setOwner(owner);
        if (running && !refit) return;  // the next tick draws the change
        redraw();
      },
      moveOwner(owner) {
        // The owner stepped or a card opened: only the figures and marks change.
        lastOwnerKey = JSON.stringify(owner && owner.tile ? owner : null);
        setOwner(owner);
        if (!running) { frame(now(), 0); render(); }
      },
      tileAtPoint,
      animate(on) {
        if (sim) sim.setStill(!on);
        if (on && !running) {
          running = true;
          lastTime = now();
          raf = root.requestAnimationFrame(tick);
        } else if (!on && running) {
          running = false;
          root.cancelAnimationFrame(raf);
          ownerAt = null;
          frame(now(), 0);
          render();
        }
        host.__room3dRunning = running;
      },
      destroy() {
        running = false;
        root.cancelAnimationFrame(raf);
        if (observer) observer.disconnect();
        clearFires();
        for (const group of [statics, figures, marks]) dispose(group);
        for (const cached of poseCache.values()) for (const group of cached.values()) dispose(group);
        for (const group of ownerCache.values()) dispose(group);
        cube.dispose();
        for (const value of materials.values()) value.dispose();
        renderer.dispose();
        renderer.domElement.remove();
      },
    };
  }

  root.AgenticRoom3D = {supported, create};
})(typeof globalThis !== "undefined" ? globalThis : this);
