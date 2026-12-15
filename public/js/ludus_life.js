/* The Ludus alive (owner decisions, 2 December): where each gladiator is and what he does, from his
 * agent's real state.
 *
 * Asleep: on his cot in his own barracks cell. Working, thinking, waiting for the owner, celebrating or
 * hurt: at his station (waiting, he faces the owner). Training: striking a post in the sand yard, or
 * sparring when two train at once. Idle (only Janus, owner decision): a calm stroll between the well,
 * the colonnade and the yard, with pauses. The hub walks to the specialist he hands a request to. A
 * gladiator walks smoothly along free tiles to wherever his state sends him.
 *
 * Pure and seeded: the same seats, seed and moments give the same picture. With reduced motion everyone
 * is drawn at his destination, still. Display only; nothing is sent anywhere.
 */
(function (root) {
  "use strict";

  const models = root.AgenticRoomModels || (typeof require === "function" ? require("./room3d_models.js") : null);
  const WALK_SPEED = 24;          // voxels per second on the way to work or to bed
  const STROLL_SPEED = 16;        // an idle stroll
  const RISE_MS = 500;            // getting up from the cot before walking
  const PAUSE_MS = [5000, 12000]; // how long a stroller stays at each place
  const VISIT_POSE = {thinking: "think", working: "think", speaking: "talk", waiting: "wait",
                      celebrating: "cheer", hurt: "hurt"};

  function random(seed) {
    // mulberry32: small, fast and the same everywhere.
    let state = seed >>> 0;
    return () => {
      state = (state + 0x6d2b79f5) >>> 0;
      let value = state;
      value = Math.imul(value ^ (value >>> 15), value | 1);
      value ^= value + Math.imul(value ^ (value >>> 7), value | 61);
      return ((value ^ (value >>> 14)) >>> 0) / 4294967296;
    };
  }

  function hash(text) {
    let value = 2166136261;
    for (const char of String(text)) value = Math.imul(value ^ char.charCodeAt(0), 16777619);
    return value >>> 0;
  }

  const tileOf = point => ({x: Math.floor(point.x / models.TILE), y: Math.floor(point.z / models.TILE)});

  function back(spot) {
    // Three voxels back from his station (against the way he faces): kneeling, he is lower and longer.
    const away = {west: [3, 0], east: [-3, 0], south: [0, -3], north: [0, 3]}[spot.facing] || [0, 0];
    return {...spot, x: spot.x + away[0], z: spot.z + away[1]};
  }
  const centreOf = tile => ({x: tile.x * models.TILE + models.TILE / 2, z: tile.y * models.TILE + models.TILE / 2, y: 0});
  const same = (a, b) => a.x === b.x && a.y === b.y;

  function route(world, from, goal) {
    // Waypoints from a point to a goal along free tiles (their centres), ending exactly on the goal. The
    // start or the goal may lie in a blocked tile (a cell, a station, the yard): the walk leaves or
    // enters it from a free neighbour. Without a way, he walks straight there.
    const start = tileOf(from), end = tileOf(goal);
    const free = tile => !models.blocked(world, tile);
    const neighbours = tile => [{x: tile.x, y: tile.y - 1}, {x: tile.x + 1, y: tile.y}, {x: tile.x, y: tile.y + 1},
                                {x: tile.x - 1, y: tile.y}];
    const ends = free(end) ? [end] : neighbours(end).filter(free);
    if (same(start, end) || ends.some(tile => same(tile, start))) return [goal];
    const came = new Map([[`${start.x},${start.y}`, null]]);
    const queue = [start];
    while (queue.length) {
      const tile = queue.shift();
      for (const next of neighbours(tile)) {
        const key = `${next.x},${next.y}`;
        if (came.has(key) || !free(next)) continue;
        came.set(key, tile);
        if (ends.some(item => same(item, next))) {
          const path = [];
          for (let step = next; step && !same(step, start); step = came.get(`${step.x},${step.y}`)) path.unshift(centreOf(step));
          return [...path, goal];
        }
        queue.push(next);
      }
    }
    return [goal];
  }

  function strollSpots(world) {
    // The calm idle round: drink at the well, stand by the colonnade, watch the yard.
    const tile = models.TILE;
    const spots = [{x: world.well.tile.x * tile + 10, z: (world.yard - 1) * tile + 14, y: 0, facing: "south", pose: "drink"}];
    world.colonnade.forEach((column, index) => {
      if (index % 2 === 0) spots.push({x: 12, z: column.tile.y * tile + 10, y: 0, facing: "south", pose: "rest"});
    });
    for (let x = 0; x < world.tiles.width; x += 3) {
      spots.push({x: x * tile + 10, z: world.yard * tile + 10, y: 0, facing: x + 1 < world.tiles.width ? "east" : "west",
                  pose: "rest"});
    }
    for (let x = 1; x < world.tiles.width; x += 3) {
      spots.push({x: x * tile + 10, z: (world.tiles.height - 1) * tile + 10, y: 0, facing: "north", pose: "rest"});
    }
    return spots.filter(spot => !models.blocked(world, tileOf(spot)));
  }

  function goals(world) {
    // What each agent should be doing now, from his seat: a place, a pose and the way he faces.
    const result = new Map();
    const tile = models.TILE;
    const trainers = world.seats.filter(seat => seat.state === "training").map(seat => seat.agent);
    const training = new Map();
    let sand = 0, post = 0;
    for (let index = 0; index + 1 < trainers.length && sand < world.sands.length; index += 2, sand++) {
      training.set(trainers[index], {spot: world.sands[sand].spots[0], pose: "spar"});
      training.set(trainers[index + 1], {spot: world.sands[sand].spots[1], pose: "spar"});
    }
    for (const agent of trainers) {
      if (!training.has(agent) && post < world.posts.length) training.set(agent, {spot: world.posts[post++].spot, pose: "strike"});
    }
    for (const seat of world.seats) {
      const station = world.stations.find(item => item.agent === seat.agent);
      const cell = world.cells.find(item => item.agent === seat.agent);
      const visited = seat.visiting && world.stations.find(item => item.agent === seat.visiting);
      let goal;
      if (seat.state === "walking") {
        goal = {kind: "stroll"};
      } else if (seat.state === "training") {
        goal = training.get(seat.agent) || {spot: station.spot, pose: "strike"};
      } else if (visited && VISIT_POSE[seat.state]) {
        // The hub stands across the furniture from the specialist (in the aisle west of his station),
        // facing him: both stay in view instead of hiding each other.
        goal = {spot: {x: (visited.tile.x - 1) * tile + 8, z: visited.tile.y * tile + 12, y: 0, facing: "east"},
                pose: VISIT_POSE[seat.state]};
      } else if (seat.state === "speaking") goal = {spot: station.spot, pose: "talk"};
      else if (seat.state === "thinking") goal = {spot: station.spot, pose: "think"};
      else if (seat.state === "working") goal = {spot: station.spot, pose: `work-${station.kind}`};
      else if (seat.state === "waiting") goal = {spot: {...station.spot, facing: "south"}, pose: "wait"};
      else if (seat.state === "celebrating") goal = {spot: station.spot, pose: "cheer"};
      else if (seat.state === "hurt") goal = {spot: back(station.spot), pose: "hurt"};
      else goal = {kind: "sleep", spot: {x: cell.bed.x + 4, z: 10, y: 0, facing: "north"}, bed: cell.bed};
      if (!goal.kind) goal.kind = "stand";
      goal.key = goal.kind === "stroll" ? "stroll"
        : `${goal.kind}:${goal.pose || ""}@${goal.spot.x},${goal.spot.z},${goal.spot.facing}`;
      result.set(seat.agent, goal);
    }
    return result;
  }

  function create(world, options) {
    const seed = (options && options.seed) || 1;
    let still = Boolean(options && options.still);
    let layout = world;
    let spots = strollSpots(world);
    let clock = null;
    const agents = new Map();

    function settle(record, goal) {
      // Puts him straight at his goal: asleep on his cot, at work, or standing where he strolls.
      record.path = [];
      if (goal.kind === "sleep") {
        Object.assign(record, {x: goal.bed.x, y: goal.bed.y, z: goal.bed.z, facing: "south", pose: "sleep", mode: "rest"});
      } else if (goal.kind === "stroll") {
        const station = layout.stations.find(item => item.agent === record.agent);
        const start = record.mode === "pause" || record.mode === "walk" ? null
          : {x: station.tile.x * models.TILE + 10, z: (station.tile.y + 1) * models.TILE + 10, y: 0, facing: "south"};
        if (start) Object.assign(record, start);
        Object.assign(record, {y: 0, pose: "rest", mode: "pause", pauseUntil: null});
      } else {
        Object.assign(record, {x: goal.spot.x, y: goal.spot.y, z: goal.spot.z, facing: goal.spot.facing, pose: goal.pose,
                               mode: "rest"});
      }
    }

    function walk(record, target, speed) {
      record.path = route(layout, record, target);
      record.speed = speed;
      record.pose = "stride";
      record.mode = "walk";
    }

    function retarget(record, goal) {
      record.goal = goal;
      if (still) { settle(record, goal); return; }
      if (record.pose === "sleep") {
        // He gets up beside his cot first, then walks.
        const cell = layout.cells.find(item => item.agent === record.agent);
        Object.assign(record, {x: cell.bed.x + 4, y: 0, z: 10, facing: "south", pose: "rest", mode: "rise",
                               riseUntil: (clock || 0) + RISE_MS, path: []});
        return;
      }
      if (goal.kind === "stroll") { record.mode = "pause"; record.pose = "rest"; record.pauseUntil = null; return; }
      walk(record, goal.spot, WALK_SPEED);
    }

    function startGoal(record) {
      const goal = record.goal;
      if (goal.kind === "stroll") { record.mode = "pause"; record.pose = "rest"; record.pauseUntil = null; }
      else walk(record, goal.spot, WALK_SPEED);
    }

    function arrive(record, time) {
      const goal = record.goal;
      if (goal.kind === "sleep") { settle(record, goal); return; }
      if (goal.kind === "stand") { settle(record, goal); return; }
      const spot = record.strollTo;
      Object.assign(record, {pose: spot.pose, facing: spot.facing, mode: "pause",
                             pauseUntil: time + PAUSE_MS[0] + record.rand() * (PAUSE_MS[1] - PAUSE_MS[0])});
    }

    function stroll(record) {
      // Somewhere else each time; after two other stops he goes to drink at the well.
      const well = spots.find(spot => spot.pose === "drink");
      let choice = well && (record.sinceDrink || 0) >= 2 && record.strollTo !== well ? well : null;
      if (!choice) {
        const choices = spots.filter(spot => spot !== record.strollTo);
        if (!choices.length) return;
        choice = choices[Math.floor(record.rand() * choices.length)];
      }
      record.sinceDrink = choice.pose === "drink" ? 0 : (record.sinceDrink || 0) + 1;
      record.strollTo = choice;
      walk(record, choice, STROLL_SPEED);
    }

    function advance(record, time, elapsed) {
      if (still) return;
      if (record.mode === "rise") {
        if (time < record.riseUntil) return;
        startGoal(record);
      }
      if (record.mode === "pause") {
        if (record.pauseUntil === null) record.pauseUntil = time + PAUSE_MS[0] * record.rand();
        else if (time >= record.pauseUntil) stroll(record);
      }
      if (record.mode !== "walk") return;
      let budget = record.speed * elapsed / 1000;
      while (budget > 0 && record.path.length) {
        const next = record.path[0];
        const dx = next.x - record.x, dz = next.z - record.z;
        const distance = Math.hypot(dx, dz);
        if (distance > 0.001) record.facing = Math.abs(dx) >= Math.abs(dz) ? (dx > 0 ? "east" : "west") : (dz > 0 ? "south" : "north");
        if (distance <= budget) {
          Object.assign(record, {x: next.x, z: next.z, y: next.y || 0});
          record.path.shift();
          budget -= distance;
        } else {
          record.x += dx * budget / distance;
          record.z += dz * budget / distance;
          record.y += ((next.y || 0) - record.y) * budget / distance;
          budget = 0;
        }
      }
      if (!record.path.length) arrive(record, time);
    }

    function update(next) {
      // A new picture of the seats (and maybe a new roster): those whose goal changed set off for it;
      // everyone else carries on; a newcomer starts where his state puts him.
      layout = next;
      spots = strollSpots(next);
      const wanted = goals(next);
      for (const agent of [...agents.keys()]) if (!wanted.has(agent)) agents.delete(agent);
      for (const [agent, goal] of wanted) {
        let record = agents.get(agent);
        if (!record) {
          const rand = random(seed ^ hash(agent));
          record = {agent, type: models.gladiatorType(agent), rand, phase: Math.floor(rand() * 1000), path: [], goal};
          agents.set(agent, record);
          settle(record, goal);
        } else if (record.goal.key !== goal.key) {
          retarget(record, goal);
        } else {
          record.goal = goal;
        }
      }
    }

    function at(time) {
      const elapsed = clock === null ? 0 : Math.max(0, time - clock);
      clock = time;
      for (const record of agents.values()) advance(record, time, elapsed);
      return [...agents.values()].map(record => {
        const frames = models.FRAMES[record.pose] || 1;
        const frame = still ? 0 : Math.floor((time + record.phase) / (models.FRAME_MS[record.pose] || 1000)) % frames;
        return {agent: record.agent, type: record.type, x: record.x, y: record.y, z: record.z, facing: record.facing,
                pose: record.pose, frame};
      });
    }

    function setStill(on) {
      // Reduced motion or the owner's Motion switch: everyone goes straight to his goal and holds still.
      still = Boolean(on);
      if (still) for (const record of agents.values()) settle(record, record.goal);
    }

    update(world);
    return {at, update, setStill};
  }

  const api = {create, route, WALK_SPEED, STROLL_SPEED};
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.AgenticLudusLife = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
