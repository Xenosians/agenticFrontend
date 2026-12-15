"use strict";
// The Ludus alive (owner decisions, 2 December): where every gladiator goes and what he does, from his
// agent's real state. Pure and seeded: the same seats and time give the same picture, so the browser can
// redraw any moment and these tests can replay it. Display only; nothing is sent anywhere.
const {test} = require("node:test");
const assert = require("node:assert/strict");
const room = require("../public/js/room3d_models.js");
const life = require("../public/js/ludus_life.js");

const ROSTER = ["hub", "access-specialist", "jira-specialist", "networking-specialist", "proxmox-specialist"];

function world(states, extra) {
  const seats = ROSTER.map(agent => ({agent, state: (states || {})[agent] || "sleeping", visiting: ""}));
  for (const [agent, values] of Object.entries(extra || {})) Object.assign(seats.find(s => s.agent === agent), values);
  return room.worldLayout(seats, 4);
}

function run(layout, seconds, options) {
  // Advances a fresh simulation second by second and returns every frame's figures.
  const sim = life.create(layout, Object.assign({seed: 7}, options));
  const frames = [];
  for (let t = 0; t <= seconds * 1000; t += 250) frames.push(sim.at(t));
  return {sim, frames};
}

const byAgent = (figures, agent) => figures.find(figure => figure.agent === agent);
const tileOf = (layout, figure) => room.tileAt(layout, figure.x, figure.z);

test("a sleeping agent lies on his own cot in his barracks cell", () => {
  const layout = world({hub: "walking"});
  const {frames} = run(layout, 2);
  for (const agent of ROSTER.slice(1)) {
    const figure = byAgent(frames.at(-1), agent);
    const cell = layout.cells.find(item => item.agent === agent);
    assert.equal(figure.pose, "sleep", agent);
    assert.deepEqual([figure.x, figure.y, figure.z], [cell.bed.x, cell.bed.y, cell.bed.z], agent);
  }
});

test("with nothing running only Janus strolls: he walks, pauses, drinks or watches the yard", () => {
  const layout = world({hub: "walking"});
  const {frames} = run(layout, 120);
  const hub = frames.map(figures => byAgent(figures, "hub"));
  const poses = new Set(hub.map(figure => figure.pose));
  assert.ok(poses.has("stride") && poses.has("rest"), [...poses].join(","));
  const tiles = new Set(hub.map(figure => {
    const tile = tileOf(layout, figure);
    return tile ? `${tile.x},${tile.y}` : "off";
  }));
  assert.ok(tiles.size >= 4, `he should stroll around, visited ${[...tiles].join(" ")}`);
  // Calm: he pauses between walks (owner decision 4).
  assert.ok(hub.filter(figure => figure.pose === "stride").length < hub.length * 0.7);
  // He never walks through a station, a post, the barracks or a wall.
  for (const figure of hub.filter(item => item.pose === "stride")) {
    const tile = tileOf(layout, figure);
    assert.ok(tile && !room.blocked(layout, tile), `walked onto ${JSON.stringify(tile)}`);
  }
  // The others stay asleep the whole time.
  for (const figures of frames) for (const agent of ROSTER.slice(1)) assert.equal(byAgent(figures, agent).pose, "sleep");
});

test("a woken agent walks from his cell to his station and works there with his station's tool", () => {
  const sleeping = world({hub: "walking"});
  const sim = life.create(sleeping, {seed: 3});
  sim.at(0);
  sim.update(world({hub: "thinking", "proxmox-specialist": "working"}, {hub: {visiting: "proxmox-specialist"}}));
  const station = sleeping.stations.find(item => item.agent === "proxmox-specialist");
  let walked = false, figure;
  for (let t = 250; t <= 30000; t += 250) {
    figure = byAgent(sim.at(t), "proxmox-specialist");
    if (figure.pose === "stride") walked = true;
  }
  assert.ok(walked, "he must walk, not appear");
  assert.equal(figure.pose, "work-forge");
  assert.deepEqual([figure.x, figure.z, figure.facing], [station.spot.x, station.spot.z, station.spot.facing]);
});

test("answer synthesis gives the named agent a talking pose", () => {
  const layout = world({hub: "speaking"});
  const figure = byAgent(run(layout, 10).frames.at(-1), "hub");
  assert.equal(figure.pose, "talk");
});

test("each awake state has its own place and pose", () => {
  const layout = world({hub: "working", "access-specialist": "waiting", "jira-specialist": "thinking",
                        "networking-specialist": "hurt", "proxmox-specialist": "celebrating"});
  const final = run(layout, 40).frames.at(-1);
  const at = agent => byAgent(final, agent);
  const spot = agent => layout.stations.find(item => item.agent === agent).spot;
  assert.equal(at("hub").pose, "work-tribunal");
  // Waiting for the owner's approval: at his station, facing the viewer, waving.
  assert.equal(at("access-specialist").pose, "wait");
  assert.equal(at("access-specialist").facing, "south");
  assert.equal(at("jira-specialist").pose, "think");
  assert.equal(at("networking-specialist").pose, "hurt");
  assert.equal(at("proxmox-specialist").pose, "cheer");
  for (const agent of ROSTER.filter(name => name !== "networking-specialist")) {
    assert.deepEqual([at(agent).x, at(agent).z], [spot(agent).x, spot(agent).z], agent);
  }
  // The hurt one kneels a step back from his station, inside its tile.
  const hurt = at("networking-specialist"), station = layout.stations.find(item => item.agent === "networking-specialist");
  assert.deepEqual(tileOf(layout, hurt), station.tile);
  assert.ok(Math.hypot(hurt.x - spot("networking-specialist").x, hurt.z - spot("networking-specialist").z) === 3);
});

test("training: one trainer strikes a post; two at once spar as a pair on the sand", () => {
  const one = world({hub: "walking", "jira-specialist": "training"});
  const lone = byAgent(run(one, 40).frames.at(-1), "jira-specialist");
  assert.equal(lone.pose, "strike");
  assert.ok(one.posts.some(post => post.spot.x === lone.x && post.spot.z === lone.z));
  const two = world({hub: "walking", "jira-specialist": "training", "proxmox-specialist": "training"});
  const final = run(two, 40).frames.at(-1);
  const pair = [byAgent(final, "jira-specialist"), byAgent(final, "proxmox-specialist")];
  assert.ok(pair.every(figure => figure.pose === "spar"));
  const sand = two.sands.find(item => item.spots.some(spot => spot.x === pair[0].x && spot.z === pair[0].z));
  assert.ok(sand, "the pair spars on a sparring sand");
  assert.ok(sand.spots.some(spot => spot.x === pair[1].x && spot.z === pair[1].z), "both on the same sand");
  // They face each other.
  assert.deepEqual(new Set(pair.map(figure => figure.facing)), new Set(["east", "west"]));
});

test("on a hand-off the hub walks to the specialist and stands beside his station", () => {
  const layout = world({hub: "thinking", "proxmox-specialist": "working"}, {hub: {visiting: "proxmox-specialist"}});
  const final = run(layout, 40).frames.at(-1);
  const hub = byAgent(final, "hub");
  const station = layout.stations.find(item => item.agent === "proxmox-specialist");
  const tile = tileOf(layout, hub);
  assert.ok(Math.abs(tile.x - station.tile.x) + Math.abs(tile.y - station.tile.y) === 1, JSON.stringify(tile));
  assert.ok(!room.blocked(layout, tile));
  assert.equal(hub.pose, "think");
});

test("a specialist who stops working walks back to his cell and lies down", () => {
  const busy = world({hub: "walking", "proxmox-specialist": "working"});
  const sim = life.create(busy, {seed: 5});
  for (let t = 0; t <= 30000; t += 250) sim.at(t);
  sim.update(world({hub: "walking"}));
  let walked = false, figure;
  for (let t = 30250; t <= 70000; t += 250) {
    figure = byAgent(sim.at(t), "proxmox-specialist");
    if (figure.pose === "stride") walked = true;
  }
  const cell = busy.cells.find(item => item.agent === "proxmox-specialist");
  assert.ok(walked);
  assert.equal(figure.pose, "sleep");
  assert.deepEqual([figure.x, figure.z], [cell.bed.x, cell.bed.z]);
});

test("walking is smooth: each frame moves a little along free tiles, never jumps", () => {
  const sim = life.create(world({hub: "walking"}), {seed: 11});
  sim.at(0);
  sim.update(world({hub: "walking", "networking-specialist": "working"}));
  let last = null;
  for (let t = 100; t <= 30000; t += 100) {
    const figure = byAgent(sim.at(t), "networking-specialist");
    if (last && figure.pose === "stride") {
      const step = Math.hypot(figure.x - last.x, figure.z - last.z);
      assert.ok(step <= life.WALK_SPEED * 0.1 + 0.001, `jumped ${step.toFixed(2)} in 100 ms`);
    }
    last = figure;
  }
});

test("the same seed and moments give the same picture; another seed strolls elsewhere", () => {
  const layout = world({hub: "walking"});
  const a = run(layout, 60, {seed: 1}).frames, b = run(layout, 60, {seed: 1}).frames;
  assert.deepEqual(a, b);
  const c = run(layout, 60, {seed: 2}).frames;
  assert.notDeepEqual(a.map(f => byAgent(f, "hub")), c.map(f => byAgent(f, "hub")));
});

test("reduced motion: everyone is drawn at his destination at once, standing still", () => {
  const layout = world({hub: "thinking", "proxmox-specialist": "working"}, {hub: {visiting: "proxmox-specialist"}});
  const sim = life.create(world({hub: "walking"}), {seed: 4, still: true});
  sim.at(0);
  sim.update(layout);
  const figures = sim.at(250);
  const station = layout.stations.find(item => item.agent === "proxmox-specialist");
  const smith = byAgent(figures, "proxmox-specialist");
  assert.deepEqual([smith.x, smith.z, smith.pose, smith.frame], [station.spot.x, station.spot.z, "work-forge", 0]);
  for (const figure of figures) assert.equal(figure.frame, 0);
  // The hub's stroll does not move either: the same frame later still.
  const idle = life.create(world({hub: "walking"}), {seed: 4, still: true});
  assert.deepEqual(byAgent(idle.at(0), "hub"), byAgent(idle.at(60000), "hub"));
});

test("a roster change keeps everyone where he is and adds a new agent asleep in his cell", () => {
  const sim = life.create(world({hub: "walking"}), {seed: 9});
  for (let t = 0; t <= 20000; t += 250) sim.at(t);
  const before = byAgent(sim.at(20000), "hub");
  const bigger = room.worldLayout([...ROSTER, "ticket-specialist"].map(agent => ({agent, state: agent === "hub" ? "walking" : "sleeping"})), 4);
  sim.update(bigger);
  const figures = sim.at(20000);
  assert.deepEqual([byAgent(figures, "hub").x, byAgent(figures, "hub").z], [before.x, before.z]);
  const cell = bigger.cells.find(item => item.agent === "ticket-specialist");
  const newcomer = byAgent(figures, "ticket-specialist");
  assert.deepEqual([newcomer.pose, newcomer.x, newcomer.z], ["sleep", cell.bed.x, cell.bed.z]);
  assert.equal(figures.length, ROSTER.length + 1);
});

test("nobody passes into furniture or another gladiator wherever his state puts him", () => {
  // A shared voxel would flicker (z-fighting): every working, waiting, training, drinking and sleeping
  // place is checked in every frame against the furniture, the lit fires and the others.
  const states = ["working", "thinking", "waiting", "celebrating", "hurt", "training", "sleeping"];
  const roster = ["hub", "access-specialist", "jira-specialist", "networking-specialist", "proxmox-specialist",
                  "operations-specialist"];
  // Every state for all at once (the hub visiting each specialist in turn), and each agent training
  // alone, so every gladiator type strikes a post.
  const scenes = [];
  for (const state of states) {
    for (const visiting of ["", ...roster.slice(1)]) {
      scenes.push(roster.map(agent => ({agent, state: agent === "hub" && visiting ? "thinking" : state,
                                        visiting: agent === "hub" ? visiting : ""})));
    }
  }
  for (const trainer of roster) {
    scenes.push(roster.map(agent => ({agent, state: agent === trainer ? "training" : "sleeping", visiting: ""})));
  }
  for (const seats of scenes) {
    {
      const layout = room.worldLayout(seats, 3);
      const taken = new Map();
      for (const object of room.furniture(layout)) for (const [x, y, z] of object.voxels) taken.set(`${x},${y},${z}`, object.kind);
      for (const fire of room.fires(layout, new Set(roster), 0)) for (const [x, y, z] of fire.voxels) taken.set(`${x},${y},${z}`, "fire");
      const sim = life.create(layout, {seed: 1, still: true});
      for (const frame of [0, 1, 2, 3]) {
        const used = new Map();
        for (const figure of sim.at(0)) {
          const drawn = room.figureAt({...figure, frame: frame % room.FRAMES[figure.pose]});
          for (const [x, y, z] of drawn.model.voxels) {
            const key = `${x + drawn.x},${y + drawn.y},${z + drawn.z}`;
            assert.ok(!taken.has(key), `${figure.agent} (${figure.pose}) passes into the ${taken.get(key)} at ${key}`);
            assert.ok(!used.has(key) || used.get(key) === figure.agent,
                      `${figure.agent} (${figure.pose}) overlaps ${used.get(key)} at ${key}`);
            used.set(key, figure.agent);
          }
        }
      }
    }
  }
});

test("the hub's idle round: the well, the colonnade and the yard, never in anything", () => {
  const layout = room.worldLayout(ROSTER.map(agent => ({agent, state: agent === "hub" ? "walking" : "sleeping"})), 4);
  const taken = new Set();
  for (const object of room.furniture(layout)) for (const [x, y, z] of object.voxels) taken.add(`${x},${y},${z}`);
  for (const fire of room.fires(layout, new Set(["hub"]), 0)) for (const [x, y, z] of fire.voxels) taken.add(`${x},${y},${z}`);
  const sim = life.create(layout, {seed: 3});
  const poses = new Set();
  for (let t = 0; t <= 300000; t += 500) {
    const hub = sim.at(t).find(figure => figure.agent === "hub");
    poses.add(hub.pose);
    if (hub.pose === "stride") continue;
    const drawn = room.figureAt(hub);
    for (const [x, y, z] of drawn.model.voxels) {
      assert.ok(!taken.has(`${x + drawn.x},${y + drawn.y},${z + drawn.z}`), `the hub (${hub.pose}) stands in furniture`);
    }
  }
  assert.ok(poses.has("drink"), "in five minutes he drinks at the well at least once");
});
