/* The Ludus in 2.5D (owner decisions, 17 November and 2 December): monochrome voxel models and the
 * ludus layout, without three.js.
 *
 * Every model is a list of voxels [x, y, z, tone, part] inside model.size (x right, y up, z toward the
 * figure's front), built from original geometry (no third-party art). worldLayout() places the
 * barracks, the stations, the sand yard and the well on the tiles of src/app/world.nim; the renderer
 * (room3d.js) turns voxels into lit cubes and ludus_life.js decides where each gladiator stands, so all
 * placement is testable here. The camera looks from +x, +y, +z: a figure facing "south" (+z) faces it.
 */
(function (root) {
  "use strict";

  // Monochrome only: the ink, three greys and the light tone.
  const TONES = ["#111111", "#3a3a3a", "#6b6b6b", "#a8a8a8", "#e8e8e8"];
  const [INK, DARK, MID, LIGHT, PALE] = TONES;
  // Parts that give light rather than take it: fire, thought dots, sleep marks, floor rings.
  const UNLIT_PARTS = ["fire", "thought", "zed", "ring", "speech"];
  const TILE = 20;
  const FACINGS = ["south", "east", "north", "west"];

  // How many frames each pose has; a frame lasts FRAME_MS[pose] milliseconds in the renderer.
  const FRAMES = {rest: 1, stride: 4, think: 2, talk: 2, "work-scribe": 2, "work-forge": 2, "work-brazier": 2, "work-gate": 2,
                  "work-tribunal": 2, wait: 1, strike: 2, spar: 2, drink: 2, sleep: 2, cheer: 2, hurt: 1};
  const POSES = Object.keys(FRAMES);
  const FRAME_MS = {rest: 1000, stride: 150, think: 700, talk: 520, "work-scribe": 420, "work-forge": 260, "work-brazier": 520,
                    "work-gate": 480, "work-tribunal": 640, wait: 1000, strike: 300, spar: 280, drink: 900,
                    sleep: 1100, cheer: 320, hurt: 1000};

  function builder(size, shiftZ) {
    const cells = new Map();
    const parts = new Set();
    const dz = shiftZ || 0;
    // A voxel outside the model would be cut off; it is counted so tests catch a clipped pose.
    let dropped = 0;
    function put(x, y, z, tone, part) {
      z += dz;
      if (x < 0 || y < 0 || z < 0 || x >= size[0] || y >= size[1] || z >= size[2]) { dropped++; return; }
      cells.set(`${x},${y},${z}`, [x, y, z, tone, part]);
      parts.add(part);
    }
    function box(x0, y0, z0, x1, y1, z1, tone, part) {
      for (let x = Math.min(x0, x1); x <= Math.max(x0, x1); x++) {
        for (let y = Math.min(y0, y1); y <= Math.max(y0, y1); y++) {
          for (let z = Math.min(z0, z1); z <= Math.max(z0, z1); z++) put(x, y, z, tone, part);
        }
      }
    }
    return {put, box, done: () => ({size, voxels: [...cells.values()], parts: [...parts], dropped})};
  }

  /* Gladiators by type (owner decision, 2 December): the hub a murmillo (crested helmet, tall shield);
   * the scribes a thraex (curved sica, small crest); the forge a secutor (smooth helmet, gladius);
   * networking a retiarius (net and trident, bare-headed); the gate a hoplomachus (spear, small round
   * shield, crest). A standing figure is drawn in a 9 x 22 x 17 box with his feet at its centre (x 4,
   * z 8), so a quarter turn keeps him on the same spot; x 0-1 is his shield side, x 7-8 his weapon side,
   * and his front faces +z. Poses are written with the body at z 3-5 (FIGURE_SHIFT moves them). */
  const TYPES = {
    murmillo: {helmet: "brim", crest: "plume", shield: "tall", weapon: "gladius"},
    thraex: {helmet: "brim", crest: "crest", shield: "small", weapon: "sica"},
    secutor: {helmet: "smooth", crest: "", shield: "medium", weapon: "gladius"},
    retiarius: {helmet: "", crest: "", shield: "", weapon: "trident"},
    hoplomachus: {helmet: "brim", crest: "crest", shield: "round", weapon: "spear"},
  };
  const STANDING = [9, 22, 17];
  const FIGURE_SHIFT = 4;
  const LYING = [9, 9, 17];  // a sleeper fits his cot's footprint exactly

  function poseOf(pose, frame) {
    const step = frame % 2;
    switch (pose) {
      case "stride": return {stride: [1, 0, -1, 0][frame % 4], bob: frame % 2, arms: "swing"};
      case "think": return {arms: "chin", dots: step + 2};
      case "talk": return {arms: "proclaim", step, speech: step + 1};
      case "work-scribe": return {arms: "write", tool: "tablet", step};
      case "work-forge": return {arms: "hammer", tool: "hammer", step};
      case "work-brazier": return {arms: "stoke", tool: "poker", step};
      case "work-gate": return {arms: "unlock", tool: "key", step};
      case "work-tribunal": return {arms: "proclaim", tool: "scroll", step};
      case "wait": return {arms: "wave"};
      case "strike": return {arms: "thrust", thrust: step, lean: step};
      case "spar": return {arms: "parry", thrust: step, crouch: 1 - step};
      case "drink": return {arms: "drink", sip: step};
      case "sleep": return {lying: true, breathe: step};
      case "cheer": return {arms: "raised", hop: step};
      case "hurt": return {kneel: true, arms: "low"};
      default: return {arms: "rest"};
    }
  }

  function gladiator(type, pose, frame) {
    if (!TYPES[type]) type = "thraex";
    if (!FRAMES[pose]) pose = "rest";
    const gear = TYPES[type];
    const p = poseOf(pose, frame || 0);
    if (p.lying) return lying(gear, p);
    const b = builder(STANDING, FIGURE_SHIFT);
    const lift = p.hop ? 1 : 0;
    const drop = (p.kneel ? 3 : 0) + (p.crouch ? 1 : 0);
    // Legs: bare with dark greaves; a stride moves one foot forward and the other back. A kneeling
    // gladiator rests one knee on the sand.
    if (p.kneel) {
      b.box(2, 0, 2, 3, 2, 3, DARK, "legs");
      b.box(5, 0, 2, 6, 0, 6, DARK, "legs");
      b.box(5, 1, 6, 6, 2, 6, DARK, "legs");
    } else {
      const stride = p.stride || 0;
      b.box(2, lift, 3 + Math.max(0, stride), 3, 5 + lift - (p.crouch || 0), 4 + Math.max(0, stride), DARK, "legs");
      b.box(5, lift, 3 + Math.max(0, -stride), 6, 5 + lift - (p.crouch || 0), 4 + Math.max(0, -stride), DARK, "legs");
    }
    // Torso: a light subligaculum and a dark belt; a manica (dark sleeve) on the weapon arm comes with
    // the arms. A lean tips the shoulders forward one voxel.
    const hip = 6 + lift - drop;
    const shoulder = hip + 5;
    const lean = p.lean ? 1 : 0;
    b.box(2, hip, 3, 6, hip + 1, 5, LIGHT, "torso");
    b.box(2, hip + 2, 3, 6, hip + 2, 5, INK, "torso");
    b.box(2, hip + 3, 3 + lean, 6, shoulder, 5 + lean, LIGHT, "torso");
    head(b, gear, 3, shoulder + 1, 3 + lean);
    shield(b, gear, hip, shoulder, p);
    arms(b, gear, shoulder, hip, p, lean);
    if (p.speech) {
      b.put(7, shoulder + 6, 7, PALE, "speech");
      if (p.speech > 1) b.put(8, shoulder + 6, 7, PALE, "speech");
    }
    return finish(b);
  }

  function head(b, gear, x, y, z) {
    // A helmet with a dark visor across its front, or the retiarius's bare head with a dark brow.
    if (!gear.helmet) {
      b.box(x, y, z, x + 2, y + 2, z + 2, LIGHT, "head");
      b.box(x, y + 2, z, x + 2, y + 2, z + 1, DARK, "head");
      b.put(x + 1, y + 1, z + 2, INK, "head");
      return;
    }
    b.box(x, y, z, x + 2, y + 3, z + 2, PALE, "helmet");
    b.box(x, y + 1, z + 2, x + 2, y + 2, z + 2, INK, "helmet");
    if (gear.helmet === "brim") b.box(x - 1, y, z - 1, x + 3, y, z + 3, MID, "helmet");
    if (gear.crest === "plume") {
      // The murmillo's tall crest: a dark fan from brow to nape, trailing down his back.
      b.box(x + 1, y + 4, z - 1, x + 1, y + 5, z + 2, INK, "plume");
      b.box(x + 1, y + 6, z, x + 1, y + 6, z + 1, INK, "plume");
      b.box(x + 1, y + 2, z - 1, x + 1, y + 3, z - 1, INK, "plume");
    } else if (gear.crest === "crest") {
      b.box(x + 1, y + 4, z, x + 1, y + 4, z + 2, DARK, "crest");
      b.put(x + 1, y + 5, z + 1, DARK, "crest");
    }
  }

  function shield(b, gear, hip, shoulder, p) {
    if (!gear.shield) {
      // The retiarius has no shield: his net hangs from the shield-side hand.
      const low = p.arms === "parry" || p.arms === "thrust" ? hip + 2 : hip - 3;
      b.box(0, Math.max(0, low), 4, 1, Math.max(0, low) + 4, 6, MID, "net");
      b.put(1, Math.max(0, low) + 2, 5, INK, "net");
      b.box(1, shoulder - 3, 4, 1, shoulder - 1, 4, LIGHT, "arms");
      return;
    }
    const down = p.arms === "low" || p.kneel;
    const raised = p.arms === "parry" ? 2 : 0;
    const tall = {tall: 9, medium: 6, small: 4, round: 4}[gear.shield];
    const top = down ? hip : Math.min(STANDING[1] - 1, shoulder + raised + (gear.shield === "tall" ? 1 : 0));
    const bottom = Math.max(0, top - tall + 1);
    const front = gear.shield === "round" ? 5 : 4;
    b.box(0, bottom, front - 1, 1, top, front + (gear.shield === "tall" ? 2 : 1), MID, "shield");
    b.put(0, Math.floor((top + bottom) / 2), front, INK, "shield");
  }

  function weapon(b, gear, x, y, z, along) {
    // The weapon in the right hand at (x, y, z): "up" (raised), "front" (thrust) or "down" (lowered).
    // A sword's blade runs from the hand; a spear or trident is held mid-shaft (front, up) or stands
    // upright with its butt on the sand (down).
    const part = gear.weapon;
    const long = part === "spear" || part === "trident";
    const tip = (tx, ty, tz, spread) => {
      if (part === "spear") b.put(tx, ty, tz, LIGHT, part);
      if (part === "trident") { b.put(tx, ty, tz, PALE, part); spread(); }
    };
    if (along === "front") {
      // Held mid-shaft, a spear or trident reaches exactly as far forward as a sword (z + 4).
      for (let at = long ? z - 4 : z + 1; at <= (long ? z + 3 : z + 4); at++) b.put(x, y, at, PALE, part);
      if (part === "sica") b.put(x, y + 1, z + 4, PALE, part);
      tip(x, y, z + 4, () => { b.put(x, y + 1, z + 3, PALE, part); b.put(x, y - 1, z + 3, PALE, part); });
    } else if (along === "up") {
      for (let at = long ? y - 2 : y + 1; at <= (long ? y + 5 : y + 4); at++) b.put(x, at, z, PALE, part);
      if (part === "sica") b.put(x, y + 4, z + 1, PALE, part);
      tip(x, y + 6, z, () => { b.put(x, y + 5, z + 1, PALE, part); b.put(x, y + 5, z - 1, PALE, part); });
    } else if (long) {
      for (let at = 0; at <= y + 7; at++) b.put(x, at, z, PALE, part);
      tip(x, y + 8, z, () => { b.put(x, y + 7, z + 1, PALE, part); b.put(x, y + 7, z - 1, PALE, part); });
    } else {
      for (let at = y - 1; at >= Math.max(0, y - 4); at--) b.put(x, at, z, PALE, part);
      if (part === "sica") b.put(x, Math.max(0, y - 4), z + 1, PALE, part);
    }
  }

  function arms(b, gear, shoulder, hip, p, lean) {
    const z = 4 + lean;
    switch (p.arms) {
      case "swing": {
        const forward = p.stride > 0 ? 1 : 0;
        b.box(7, shoulder - 3, z + forward, 7, shoulder - 1, z + forward, DARK, "arms");
        weapon(b, gear, 8, shoulder - 3, z + forward, "down");
        break;
      }
      case "chin": {
        b.box(7, shoulder - 1, z, 7, shoulder + 1, z + 1, DARK, "arms");
        b.box(6, shoulder + 1, z + 2, 6, shoulder + 1, z + 2, DARK, "arms");
        weapon(b, gear, 8, shoulder - 4, z - 1, "down");
        b.put(7, shoulder + 5, 7, PALE, "thought");
        if (p.dots >= 2) b.put(8, shoulder + 6, 8, PALE, "thought");
        if (p.dots >= 3) b.box(7, STANDING[1] - 2, 7, 8, STANDING[1] - 1, 8, PALE, "thought");
        break;
      }
      case "write":
        // A wax tablet held in the shield hand, the stylus scratching it.
        b.box(3, shoulder - 3, z + 2, 5, shoulder - 2, z + 2, LIGHT, "tablet");
        b.box(7, shoulder - 2, z, 7, shoulder - 1, z + 1, DARK, "arms");
        b.put(6, shoulder - 2 + p.step, z + 3, INK, "arms");
        break;
      case "hammer":
        // Raised high, then down on the anvil (its top is at y 4, beside his weapon hand).
        if (p.step) {
          b.box(7, shoulder - 1, z, 7, shoulder, z + 1, DARK, "arms");
          b.box(8, shoulder + 1, z + 1, 8, shoulder + 3, z + 1, MID, "hammer");
          b.box(8, shoulder + 4, z, 8, shoulder + 4, z + 2, INK, "hammer");
        } else {
          b.box(7, hip + 1, z, 7, shoulder - 1, z + 1, DARK, "arms");
          b.box(8, hip, z + 1, 8, hip + 1, z + 1, MID, "hammer");
          b.box(8, hip - 1, z, 8, hip - 1, z + 2, INK, "hammer");
        }
        break;
      case "stoke":
        b.box(7, shoulder - 2, z, 7, shoulder - 1, z + 1, DARK, "arms");
        b.box(8, shoulder - 3 - p.step, z + 2, 8, shoulder - 2 - p.step, z + 4, INK, "poker");
        break;
      case "unlock":
        b.box(7, shoulder - 2, z, 7, shoulder - 1, z + 2, DARK, "arms");
        b.box(7, shoulder - 1 + p.step, z + 3, 8, shoulder - 1 + p.step, z + 3, PALE, "key");
        break;
      case "proclaim":
        // The hub reads a decree, the scroll raised, then lowered.
        b.box(7, shoulder, z, 7, shoulder + 1 + p.step, z + 1, DARK, "arms");
        b.box(6, shoulder + 2 + p.step, z + 2, 8, shoulder + 2 + p.step, z + 2, PALE, "scroll");
        break;
      case "wave":
        // Waiting for the owner's approval: the weapon arm raised, palm out.
        b.box(7, shoulder, z, 7, shoulder + 3, z, DARK, "arms");
        b.put(8, shoulder + 3, z, LIGHT, "arms");
        weapon(b, gear, 8, shoulder - 2, z + 1, "down");
        break;
      case "thrust":
      case "parry":
        b.box(7, shoulder - 1, z, 7, shoulder - 1, z + 1 + p.thrust, DARK, "arms");
        weapon(b, gear, 7, shoulder - 1, z + 1 + p.thrust, "front");
        break;
      case "drink":
        b.box(7, shoulder - 1, z, 7, shoulder + p.sip, z + 1, DARK, "arms");
        b.box(6, shoulder + p.sip, z + 2, 6, shoulder + 1 + p.sip, z + 2, LIGHT, "cup");
        break;
      case "raised":
        b.box(7, shoulder, z, 7, shoulder + 2, z, DARK, "arms");
        weapon(b, gear, 7, shoulder + 2, z, "up");
        break;
      case "low":
        b.box(7, hip, z, 7, shoulder - 1, z, DARK, "arms");
        weapon(b, gear, 8, 1, z + 1, "front");
        break;
      default:
        b.box(7, shoulder - 3, z, 7, shoulder - 1, z, DARK, "arms");
        weapon(b, gear, 8, shoulder - 3, z, "down");
    }
  }

  function lying(gear, p) {
    // Asleep on his back on the cot (drawn on its mattress, the same footprint), head at -z (the cell's
    // back wall), feet toward the yard; his gear lies beside him. Breathing lifts his chest; a Z rises.
    const b = builder(LYING);
    b.box(2, 0, 12, 6, 1, 16, DARK, "legs");
    b.box(2, 0, 5, 6, 1 + p.breathe, 11, LIGHT, "torso");
    b.box(2, 2 + p.breathe, 7, 6, 2 + p.breathe, 7, INK, "torso");
    if (gear.helmet) b.box(3, 0, 1, 5, 2, 4, PALE, "helmet");
    else b.box(3, 0, 1, 5, 2, 4, LIGHT, "head");
    if (gear.crest === "plume") b.box(4, 3, 1, 4, 3, 4, INK, "plume");
    if (gear.shield) b.box(0, 0, 6, 1, 0, 11, MID, "shield");
    else b.box(0, 0, 6, 1, 0, 10, MID, "net");
    b.box(8, 0, 4, 8, 0, 11, PALE, gear.weapon);
    const y = 5 + p.breathe;
    b.box(4, y + 2, 2, 6, y + 2, 2, PALE, "zed");
    b.put(5, y + 1, 2, PALE, "zed");
    b.box(4, y, 2, 6, y, 2, PALE, "zed");
    return finish(b);
  }

  function finish(b) {
    return b.done();
  }

  /* The owner is the lanista (owner decision, 2 December): the master of the ludus in a long dark
   * tunic with a light border, bare-headed, a staff in his hand; no armour and no weapon. */
  function owner(frame, walking) {
    const b = builder(STANDING, FIGURE_SHIFT);
    const stride = walking ? [1, 0, -1, 0][frame % 4] : 0;
    const bob = walking ? frame % 2 : 0;
    b.box(2, 0, 3 + Math.max(0, stride), 3, 3, 4 + Math.max(0, stride), DARK, "legs");
    b.box(5, 0, 3 + Math.max(0, -stride), 6, 3, 4 + Math.max(0, -stride), DARK, "legs");
    b.box(2, 4 + bob, 2, 6, 13 + bob, 6, INK, "tunic");
    b.box(2, 4 + bob, 6, 6, 4 + bob, 6, LIGHT, "tunic");
    b.box(2, 9 + bob, 2, 6, 9 + bob, 6, MID, "tunic");
    b.box(3, 14 + bob, 3, 5, 16 + bob, 5, LIGHT, "head");
    b.box(3, 16 + bob, 3, 5, 16 + bob, 4, DARK, "head");
    b.put(4, 15 + bob, 5, INK, "head");
    // The staff, held upright on his right, swinging forward as he walks.
    const reach = walking && frame % 2 === 0 ? 1 : 0;
    b.box(8, 0, 5 + reach, 8, 18, 5 + reach, LIGHT, "staff");
    b.box(7, 10 + bob, 4, 7, 11 + bob, 5 + reach, INK, "tunic");
    return b.done();
  }

  /* A quarter turn about the vertical axis: "east" faces +x, "north" -z, "west" -x. */
  function face(model, facing) {
    const [sx, sy, sz] = model.size;
    const turn = {
      south: v => v,
      east: ([x, y, z, tone, part]) => [z, y, sx - 1 - x, tone, part],
      north: ([x, y, z, tone, part]) => [sx - 1 - x, y, sz - 1 - z, tone, part],
      west: ([x, y, z, tone, part]) => [sz - 1 - z, y, x, tone, part],
    }[facing] || (v => v);
    const size = facing === "east" || facing === "west" ? [sz, sy, sx] : [sx, sy, sz];
    return {...model, size, voxels: model.voxels.map(turn)};
  }

  /* The stations by role (owner decision, 2 December), each a tile-sized model placed at its tile's
   * corner. The furniture stands in the tile's west half; its worker stands east of it facing west, so
   * the camera sees the station's working face over his shoulder. A lit station adds only its fire. */
  const STATION_SIZE = [TILE, 18, TILE];

  function flame(b, x, y, z, frame, tall) {
    // A small flickering flame: its tip leans one way, then the other.
    const height = tall ? 3 : 2;
    b.box(x, y, z, x + 1, y, z + 1, PALE, "fire");
    for (let level = 1; level < height; level++) b.put(x + ((frame + level) % 2), y + level, z + (frame % 2), PALE, "fire");
  }

  function station(kind, lit, frame) {
    const b = builder(STATION_SIZE);
    const tick = (frame || 0) % 2;
    switch (kind) {
      case "tribunal":
        // A raised dais with a step, the standard (an eagle on a pole) at its back corner and two fire bowls.
        b.box(1, 0, 1, 18, 1, 18, MID, "platform");
        b.box(1, 2, 1, 18, 2, 1, LIGHT, "platform");
        b.box(19, 0, 6, 19, 0, 13, DARK, "platform");
        b.box(3, 2, 3, 3, 15, 3, DARK, "standard");
        b.box(4, 10, 3, 7, 14, 3, LIGHT, "standard");
        b.box(3, 16, 2, 3, 16, 4, INK, "standard");
        for (const z of [3, 16]) b.box(16, 2, z, 17, 3, z + 1, DARK, "bowl");
        if (lit) for (const z of [3, 16]) flame(b, 16, 4, z, frame, false);
        break;
      case "scribe":
        // A low table with scrolls and wax tablets, and an oil lamp.
        b.box(2, 5, 3, 9, 5, 16, LIGHT, "table");
        for (const [x, z] of [[2, 3], [9, 3], [2, 16], [9, 16]]) b.box(x, 0, z, x, 4, z, DARK, "table");
        b.box(3, 6, 5, 3, 6, 9, PALE, "scroll");
        b.box(5, 6, 4, 7, 6, 4, PALE, "scroll");
        b.box(6, 6, 7, 8, 6, 10, MID, "tablets");
        b.box(6, 7, 8, 7, 7, 10, DARK, "tablets");
        b.box(4, 6, 13, 5, 6, 14, DARK, "lamp");
        b.box(1, 0, 10, 1, 9, 13, MID, "rack");
        if (lit) b.put(4 + tick, 7, 13 + tick, PALE, "fire"), b.put(4, 8, 13 + tick, PALE, "fire");
        break;
      case "forge":
        // A stone hearth with its fire, an anvil and a quenching bucket.
        b.box(1, 0, 2, 7, 4, 8, DARK, "hearth");
        b.box(2, 4, 3, 6, 4, 7, INK, "hearth");
        b.box(11, 0, 5, 13, 2, 6, MID, "anvil");
        b.box(10, 3, 4, 15, 3, 7, DARK, "anvil");
        b.box(10, 4, 4, 15, 4, 7, LIGHT, "anvil");
        b.put(9, 4, 5, LIGHT, "anvil");
        b.box(1, 0, 14, 3, 2, 16, MID, "bucket");
        b.put(2, 2, 15, INK, "bucket");
        if (lit) {
          for (let x = 2; x <= 6; x += 2) flame(b, x, 5, 3 + ((x + tick) % 3), frame + x, true);
        }
        break;
      case "brazier":
        // The signal brazier: a tripod under a wide bowl, and a signal pole with its flag.
        for (const [x, z] of [[3, 6], [7, 6], [5, 10]]) b.box(x, 0, z, x, 8, z, DARK, "tripod");
        b.box(2, 9, 5, 8, 9, 11, DARK, "bowl");
        b.box(3, 10, 6, 7, 10, 10, INK, "coals");
        b.box(2, 10, 5, 8, 10, 5, LIGHT, "bowl");
        b.box(2, 10, 11, 8, 10, 11, LIGHT, "bowl");
        b.box(2, 10, 6, 2, 10, 10, LIGHT, "bowl");
        b.box(8, 10, 6, 8, 10, 10, LIGHT, "bowl");
        b.box(9, 0, 12, 9, 16, 12, DARK, "pole");
        b.box(9, 11, 13, 9, 16, 18, LIGHT, "flag");
        b.box(9, 13, 13, 9, 13, 18, MID, "flag");
        if (lit) {
          for (const [x, z] of [[3, 7], [5, 8], [6, 6], [4, 9]]) flame(b, x, 11, z, frame + x, true);
        }
        break;
      case "gate":
        // An iron-barred gate in a stone frame, the key ring hanging on it and a torch in a sconce.
        b.box(1, 0, 2, 2, 15, 3, MID, "frame");
        b.box(1, 0, 16, 2, 15, 17, MID, "frame");
        b.box(1, 14, 4, 2, 15, 15, MID, "frame");
        for (let z = 5; z <= 14; z += 3) b.box(1, 0, z, 1, 13, z, INK, "bars");
        b.box(1, 7, 4, 1, 7, 15, INK, "bars");
        b.box(3, 9, 9, 3, 10, 10, LIGHT, "keys");
        b.put(3, 8, 9, LIGHT, "keys");
        b.box(3, 10, 3, 3, 10, 3, DARK, "sconce");
        if (lit) flame(b, 3, 11, 3, frame, true);
        break;
      default:
        return station("scribe", lit, frame);
    }
    return b.done();
  }

  function cot() {
    // A cell's cot: a light mattress on a dark frame, the sleeper lies on top (y 2 and up).
    const b = builder([9, 2, 17]);
    b.box(0, 0, 1, 8, 0, 16, INK, "frame");
    b.box(0, 1, 1, 8, 1, 16, MID, "mattress");
    b.box(0, 1, 1, 8, 1, 2, DARK, "mattress");
    return b.done();
  }

  function partition() {
    // The low wall between two cells, open toward the yard; low, so the sleepers stay in view.
    const b = builder([1, 4, 13]);
    b.box(0, 0, 0, 0, 3, 12, MID, "partition");
    return b.done();
  }

  function pillar(torch) {
    // A column of the arcade or the colonnade; a colonnade column carries a torch sconce.
    const b = builder([3, 16, 2]);
    b.box(0, 0, 0, 1, 0, 1, MID, "pillar");
    b.box(0, 1, 0, 1, 14, 1, LIGHT, "pillar");
    b.box(0, 15, 0, 1, 15, 1, MID, "pillar");
    if (torch) b.put(2, 10, 0, DARK, "sconce");
    return b.done();
  }

  function post() {
    // A wooden training post (palus): a thick stake on a footing, bound with rope near the top.
    const b = builder([4, 16, 4]);
    b.box(0, 0, 0, 3, 0, 3, DARK, "post");
    b.box(0, 1, 0, 2, 15, 2, MID, "post");
    for (const y of [7, 12]) b.box(0, y, 0, 2, y, 2, INK, "post");
    return b.done();
  }

  function well() {
    // A stone well head with two uprights, a crossbeam and a bucket on its rope.
    const b = builder([13, 15, 13]);
    for (let x = 0; x < 13; x++) {
      for (let z = 0; z < 13; z++) {
        const distance = Math.hypot(x - 6, z - 6);
        if (distance <= 6.4 && distance >= 4.6) b.box(x, 0, z, x, 3, z, MID, "well");
        else if (distance < 4.6) b.put(x, 0, z, INK, "water");
      }
    }
    b.box(1, 4, 6, 1, 12, 6, DARK, "well");
    b.box(11, 4, 6, 11, 12, 6, DARK, "well");
    b.box(1, 13, 6, 11, 13, 6, DARK, "well");
    b.box(6, 8, 6, 6, 12, 6, PALE, "rope");
    b.box(5, 6, 5, 7, 7, 7, LIGHT, "bucket");
    return b.done();
  }

  /* Where each agent works and what he looks like (owner decision, 2 December): the hub at the
   * tribunal; tickets, Jira, knowledge, service desk, developer (and any later specialist) at a
   * scribe's table; Proxmox, operations and assets at the forge; networking at the signal brazier;
   * access and accounts at the gate. */
  const STATION_BY_WORD = {proxmox: "forge", operations: "forge", asset: "forge", networking: "brazier",
                           access: "gate", account: "gate"};
  const TYPE_BY_STATION = {tribunal: "murmillo", scribe: "thraex", forge: "secutor", brazier: "retiarius",
                           gate: "hoplomachus"};

  function stationKind(agent) {
    if (agent === "hub") return "tribunal";
    return STATION_BY_WORD[String(agent || "").split("-")[0]] || "scribe";
  }

  function gladiatorType(agent) {
    return TYPE_BY_STATION[stationKind(agent)];
  }

  // A standing figure's feet in his model, by facing (quarter turns keep the feet at the box's centre).
  function figureAnchor(facing) {
    return facing === "east" || facing === "west" ? {x: 8, z: 4} : {x: 4, z: 8};
  }

  // Where the worker of each station stands, in his tile: his tool (in the weapon hand, the camera's
  // side) lands on the furniture without passing into it (checked in the tests).
  // He stands north-east of his furniture, so the camera (from +x, +z) sees it beside him, not hidden.
  const WORK_SPOT = {tribunal: {x: 11, z: 9, y: 2, facing: "south"}, scribe: {x: 16, z: 3, y: 0, facing: "west"},
                     forge: {x: 16, z: 3, y: 0, facing: "west"}, brazier: {x: 16, z: 3, y: 0, facing: "west"},
                     gate: {x: 7, z: 6, y: 0, facing: "west"}};

  function figureAt(figure) {
    // A gladiator as drawn: his model for the pose, turned his way, with its corner on the floor. A
    // sleeper lies along his cot as built; everyone else stands with his feet on (x, z).
    const model = gladiator(figure.type, figure.pose, figure.frame);
    if (figure.pose === "sleep") return {model, x: figure.x, y: figure.y, z: figure.z};
    const anchor = figureAnchor(figure.facing);
    return {model: face(model, figure.facing), x: figure.x - anchor.x, y: figure.y, z: figure.z - anchor.z};
  }

  /* The ludus on world.nim's floor: tile rows are the barracks (row 0), an aisle, the station rows
   * (a station every third tile, with aisles between), the sand yard and the front aisle. Positions
   * (spots) are in voxels: a standing figure's feet, his elevation and the way he faces. */
  const STATION_PITCH = 3, MARGIN = 1, BARRACKS = 1, POST_PITCH = 3;

  function worldLayout(seats, columns) {
    const list = Array.isArray(seats) ? seats : [];
    const width = Math.max(1, columns);
    const rows = Math.max(1, Math.ceil(list.length / width));
    const tiles = {width: MARGIN + (width - 1) * STATION_PITCH + 1 + MARGIN,
                   height: BARRACKS + MARGIN + rows * STATION_PITCH + 2};
    const stations = list.map((seat, index) => {
      const tile = {x: MARGIN + (index % width) * STATION_PITCH,
                    y: BARRACKS + MARGIN + Math.floor(index / width) * STATION_PITCH};
      const kind = stationKind(seat.agent);
      const at = WORK_SPOT[kind];
      const spot = {x: tile.x * TILE + at.x, z: tile.y * TILE + at.z, y: at.y, facing: at.facing};
      return {agent: seat.agent, kind, tile, spot};
    });
    const cells = list.map((seat, index) => {
      const tile = {x: Math.floor(index / 2), y: 0};
      const half = index % 2;
      const x = tile.x * TILE + half * 10;
      return {agent: seat.agent, tile, half, bed: {x, y: 2, z: 1},
              door: {x: x + 4, z: TILE + 6, y: 0, facing: "north"}};
    });
    const yard = tiles.height - 2;
    const posts = [], sands = [];
    for (let x = 0; x < tiles.width - 1; x++) {
      const origin = {x: x * TILE, z: yard * TILE};
      if (x % POST_PITCH === 1) {
        // He strikes with his weapon arm, which faces the camera: he stands a little behind the post.
        posts.push({tile: {x, y: yard}, spot: {x: origin.x + 17, z: origin.z + 7, y: 0, facing: "west"}});
      } else if (x % POST_PITCH === 2) {
        sands.push({tile: {x, y: yard}, spots: [{x: origin.x + 4, z: origin.z + 10, y: 0, facing: "east"},
                                                {x: origin.x + 16, z: origin.z + 10, y: 0, facing: "west"}]});
      }
    }
    const wellTile = {x: tiles.width - 1, y: yard};
    const well = {tile: wellTile, spot: {x: wellTile.x * TILE + 17, z: yard * TILE + 10, y: 0, facing: "west"}};
    const colonnade = [];
    for (let y = BARRACKS; y < tiles.height; y++) colonnade.push({tile: {x: 0, y}, x: 0, z: y * TILE + 9});
    return {seats: list, stations, cells, yard, posts, sands, well, colonnade, tiles,
            floor: {width: tiles.width * TILE, depth: tiles.height * TILE}};
  }

  function blocked(world, tile) {
    // The same rule as world.nim: walls, the barracks, stations and the yard's posts, sand and well.
    if (!(tile.x >= 0 && tile.y >= 0 && tile.x < world.tiles.width && tile.y < world.tiles.height)) return true;
    if (tile.y < BARRACKS) return true;
    if (tile.y === world.yard && tile.x % POST_PITCH !== 0) return true;
    return world.stations.some(station => station.tile.x === tile.x && station.tile.y === tile.y);
  }

  function tileAt(world, x, z) {
    // The tile under a point on the floor, or null off the floor (a click outside walks nowhere).
    if (!(x >= 0 && z >= 0 && x < world.floor.width && z < world.floor.depth)) return null;
    return {x: Math.floor(x / TILE), y: Math.floor(z / TILE)};
  }

  function placed(model, x, y, z, object) {
    return {...object, voxels: model.voxels.map(([vx, vy, vz, tone, part]) => [vx + x, vy + y, vz + z, tone, part])};
  }

  function furniture(world) {
    // Everything that never moves: stations (cold), cots and partitions, the colonnade,
    // the training posts and the well. The renderer draws it once per layout.
    const objects = [];
    for (const item of world.stations) {
      objects.push(placed(station(item.kind, false, 0), item.tile.x * TILE, 0, item.tile.y * TILE,
                          {kind: "station", agent: item.agent}));
    }
    // One cell per agent; the rest of the back row holds spare cots, so it reads as barracks.
    for (let slot = 0; slot < world.tiles.width * 2; slot++) {
      const cell = world.cells[slot];
      const x = Math.floor(slot / 2) * TILE + (slot % 2) * 10;
      objects.push(placed(cot(), x, 0, 1, {kind: "cot", agent: cell ? cell.agent : ""}));
      if (x + 9 < world.floor.width) objects.push(placed(partition(), x + 9, 0, 0, {kind: "partition"}));
    }
    for (const column of world.colonnade) objects.push(placed(pillar(true), column.x, 0, column.z, {kind: "pillar"}));
    for (const item of world.posts) {
      objects.push(placed(post(), item.tile.x * TILE + 7, 0, item.tile.y * TILE + 9, {kind: "post"}));
    }
    objects.push(placed(well(), world.well.tile.x * TILE + 1, 0, world.well.tile.y * TILE + 4, {kind: "well"}));
    return objects;
  }

  function fires(world, awake, frame) {
    // The flames for one moment: each awake agent's station fire, and the colonnade's torches.
    const objects = [];
    for (const item of world.stations) {
      if (!awake.has(item.agent)) continue;
      const cold = new Set(station(item.kind, false, 0).voxels.map(voxel => voxel.slice(0, 3).join(",")));
      const lit = station(item.kind, true, frame);
      const flame = {...lit, voxels: lit.voxels.filter(voxel => !cold.has(voxel.slice(0, 3).join(",")))};
      objects.push(placed(flame, item.tile.x * TILE, 0, item.tile.y * TILE, {kind: "fire", agent: item.agent}));
    }
    for (const column of world.colonnade) {
      const b = builder([2, 3, 2]);
      flame(b, 0, 0, 0, frame + column.z, false);
      objects.push(placed(b.done(), column.x + 2, 11, column.z, {kind: "torch"}));
    }
    return objects;
  }

  const api = {TONES, FRAMES, FRAME_MS, POSES, FACINGS, UNLIT_PARTS, TILE, STANDING, gladiator, owner, face,
               figureAnchor, figureAt, station, cot, partition, pillar, post, well, stationKind, gladiatorType,
               worldLayout, blocked, tileAt, furniture, fires, placed};
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.AgenticRoomModels = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
