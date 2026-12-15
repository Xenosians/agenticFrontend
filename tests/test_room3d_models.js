"use strict";
// The Ludus in 2.5D (owner decisions, 17 November and 2 December): an isometric voxel ludus drawn with
// three.js. These tests cover the pure part: the gladiators by type and pose, the stations, the barracks,
// the sand yard and the floor layout, which decide what is drawn. Rendering needs WebGL and is checked in
// the browser suite; movement is tested in test_ludus_life.js.
const {test} = require("node:test");
const assert = require("node:assert/strict");
const room = require("../public/js/room3d_models.js");

const TYPES = ["murmillo", "thraex", "secutor", "retiarius", "hoplomachus"];
const KINDS = ["tribunal", "scribe", "forge", "brazier", "gate"];
const SEATS = [
  {agent: "hub", state: "walking", visiting: ""},
  {agent: "networking-specialist", state: "sleeping", visiting: ""},
  {agent: "proxmox-specialist", state: "working", visiting: ""},
];

const voxelsOf = model => model.voxels.map(([x, y, z, tone]) => `${x},${y},${z},${tone}`);
const cellsOf = model => model.voxels.map(([x, y, z]) => `${x},${y},${z}`);

function whole(model) {
  assert.ok(model.voxels.length > 0);
  for (const [x, y, z, tone] of model.voxels) {
    assert.ok(Number.isInteger(x) && Number.isInteger(y) && Number.isInteger(z));
    assert.ok(x >= 0 && y >= 0 && z >= 0 && x < model.size[0] && y < model.size[1] && z < model.size[2],
              `voxel ${x},${y},${z} outside ${model.size}`);
    assert.ok(room.TONES.includes(tone), `tone ${tone} is not monochrome`);
  }
  // No two voxels share a cell (they would z-fight), and nothing was cut off at the edge.
  assert.equal(new Set(cellsOf(model)).size, model.voxels.length);
  assert.equal(model.dropped, 0);
}

function everyPose(callback) {
  for (const type of TYPES) {
    for (const pose of room.POSES) {
      for (let frame = 0; frame < room.FRAMES[pose]; frame++) callback(type, pose, frame);
    }
  }
}

test("every model is monochrome, whole and inside its bounds", () => {
  everyPose((type, pose, frame) => whole(room.gladiator(type, pose, frame)));
  for (let frame = 0; frame < 4; frame++) for (const walking of [false, true]) whole(room.owner(frame, walking));
  for (const kind of KINDS) for (const lit of [false, true]) for (const frame of [0, 1]) whole(room.station(kind, lit, frame));
  for (const model of [room.cot(), room.post(), room.well(), room.pillar(0), room.pillar(1), room.partition()]) whole(model);
  for (const tone of room.TONES) assert.match(tone, /^#([0-9a-f])\1\1$|^#([0-9a-f]{2})\2\2$/);
});

test("the five gladiator types are told apart by their gear (owner decision, 2 December)", () => {
  const rest = Object.fromEntries(TYPES.map(type => [type, room.gladiator(type, "rest", 0)]));
  const has = (type, part) => rest[type].parts.includes(part);
  const height = (model, part) => {
    const ys = model.voxels.filter(voxel => voxel[4] === part).map(([, y]) => y);
    return Math.max(...ys) - Math.min(...ys) + 1;
  };
  // The hub's murmillo: a crested helmet and the tallest shield.
  assert.ok(has("murmillo", "plume") && has("murmillo", "helmet") && has("murmillo", "shield"));
  for (const type of ["thraex", "secutor", "hoplomachus"]) {
    assert.ok(height(rest.murmillo, "shield") > height(rest[type], "shield"), type);
  }
  // The scribes' thraex: a curved sica and a small crest.
  assert.ok(has("thraex", "sica") && has("thraex", "crest") && !has("thraex", "plume"));
  // The forge's secutor: a smooth helmet, no crest at all.
  assert.ok(has("secutor", "helmet") && has("secutor", "gladius") && !has("secutor", "crest"));
  // Networking's retiarius: net and trident, bare-headed, no shield.
  assert.ok(has("retiarius", "net") && has("retiarius", "trident") && has("retiarius", "head"));
  assert.ok(!has("retiarius", "helmet") && !has("retiarius", "shield"));
  // The gate's hoplomachus: a spear, a crest and a small round shield.
  assert.ok(has("hoplomachus", "spear") && has("hoplomachus", "crest") && has("hoplomachus", "shield"));
  for (const type of TYPES.slice(1)) assert.ok(!has(type, "plume"), `only the hub wears the plume: ${type}`);
  assert.equal(new Set(TYPES.map(type => voxelsOf(rest[type]).join(";"))).size, TYPES.length);
});

test("every pose has its own silhouette, and the lively poses move between frames", () => {
  for (const type of TYPES) {
    const shapes = new Set(room.POSES.map(pose => voxelsOf(room.gladiator(type, pose, 0)).join(";")));
    assert.equal(shapes.size, room.POSES.length, type);
  }
  for (const pose of room.POSES) assert.ok(Number.isInteger(room.FRAMES[pose]) && room.FRAMES[pose] >= 1, pose);
  for (const pose of ["stride", "think", "talk", "strike", "spar", "drink", "sleep", "cheer", "work-scribe", "work-forge",
                      "work-brazier", "work-gate", "work-tribunal"]) {
    assert.ok(room.FRAMES[pose] >= 2, `${pose} must animate`);
    for (const type of TYPES) {
      assert.notDeepEqual(voxelsOf(room.gladiator(type, pose, 0)), voxelsOf(room.gladiator(type, pose, 1)),
                          `${type} ${pose} does not move`);
    }
  }
  // An unknown pose or type falls back to a quiet standing thraex instead of failing.
  assert.deepEqual(voxelsOf(room.gladiator("dancer", "dancing", 0)), voxelsOf(room.gladiator("thraex", "rest", 0)));
});

test("a sleeper lies on his back, the hurt kneel, and each work pose holds its station's tool", () => {
  const top = model => Math.max(...model.voxels.filter(voxel => voxel[4] !== "zed" && voxel[4] !== "thought")
    .map(([, y]) => y));
  for (const type of TYPES) {
    const asleep = room.gladiator(type, "sleep", 0);
    assert.ok(top(asleep) <= 6 && asleep.size[2] > asleep.size[1] * 1.5, `${type} does not lie down`);
    assert.ok(asleep.parts.includes("zed"));
    assert.ok(top(room.gladiator(type, "hurt", 0)) < top(room.gladiator(type, "rest", 0)), `${type} hurt`);
  }
  const tools = {"work-scribe": "tablet", "work-forge": "hammer", "work-brazier": "poker", "work-gate": "key",
                 "work-tribunal": "scroll"};
  for (const [pose, part] of Object.entries(tools)) {
    for (const type of TYPES) assert.ok(room.gladiator(type, pose, 0).parts.includes(part), `${type} ${pose}: ${part}`);
  }
  assert.ok(room.gladiator("secutor", "drink", 0).parts.includes("cup"));
  assert.ok(room.gladiator("thraex", "think", 1).parts.includes("thought"));
  assert.ok(room.gladiator("murmillo", "talk", 0).parts.includes("speech"));
  assert.ok(room.gladiator("murmillo", "talk", 1).parts.includes("speech"));
});

test("the owner is the lanista: tunic and staff, bare-headed, no armour, unlike every agent", () => {
  for (const walking of [false, true]) {
    for (let frame = 0; frame < 4; frame++) {
      const owner = room.owner(frame, walking);
      for (const part of ["tunic", "staff", "head"]) assert.ok(owner.parts.includes(part), part);
      for (const armour of ["helmet", "shield", "plume", "crest", "gladius", "sica", "spear", "trident", "net"]) {
        assert.ok(!owner.parts.includes(armour), armour);
      }
      const mine = voxelsOf(owner).join(";");
      everyPose((type, pose, poseFrame) => assert.notEqual(mine, voxelsOf(room.gladiator(type, pose, poseFrame)).join(";")));
    }
  }
  assert.notDeepEqual(voxelsOf(room.owner(0, true)), voxelsOf(room.owner(1, true)));
});

test("each station is its own furniture, within a tile; a lit one only adds glowing fire", () => {
  assert.equal(new Set(KINDS.map(kind => voxelsOf(room.station(kind, true, 0)).join(";"))).size, KINDS.length);
  for (const kind of KINDS) {
    const lit = room.station(kind, true, 0), cold = room.station(kind, false, 0);
    assert.ok(lit.size[0] <= room.TILE && lit.size[2] <= room.TILE, `${kind} is wider than a tile`);
    // Cold is the same furniture without its fire: lighting it only adds glowing voxels.
    const litCells = new Map(lit.voxels.map(voxel => [voxel.slice(0, 3).join(","), voxel]));
    for (const voxel of cold.voxels) assert.deepEqual(litCells.get(voxel.slice(0, 3).join(",")), voxel, kind);
    const added = lit.voxels.length - cold.voxels.length;
    assert.ok(added > 0, `${kind} has no fire`);
    assert.equal(lit.voxels.filter(voxel => room.UNLIT_PARTS.includes(voxel[4])).length, added, kind);
    assert.notDeepEqual(voxelsOf(lit), voxelsOf(room.station(kind, true, 1)), `${kind}'s fire must flicker`);
    // No desk, screen, keyboard or stool remains (owner decision, 2 December).
    for (const part of ["screen", "keyboard", "monitor", "seat", "desk"]) assert.ok(!lit.parts.includes(part), part);
  }
  const parts = kind => room.station(kind, true, 0).parts;
  assert.ok(parts("tribunal").includes("standard") && parts("tribunal").includes("platform"));
  assert.ok(parts("scribe").includes("scroll") && parts("scribe").includes("tablets"));
  assert.ok(parts("forge").includes("anvil") && parts("forge").includes("hearth"));
  assert.ok(parts("brazier").includes("bowl"));
  assert.ok(parts("gate").includes("keys") && parts("gate").includes("bars"));
});

test("turning a model keeps it whole; facing west keeps the weapon toward the viewer", () => {
  const model = room.gladiator("thraex", "strike", 0);
  const turned = Object.fromEntries(room.FACINGS.map(facing => [facing, room.face(model, facing)]));
  assert.equal(new Set(room.FACINGS.map(facing => voxelsOf(turned[facing]).join(";"))).size, 4);
  for (const facing of room.FACINGS) {
    whole(turned[facing]);
    assert.equal(turned[facing].voxels.length, model.voxels.length);
  }
  assert.deepEqual(voxelsOf(turned.south), voxelsOf(model));
  assert.deepEqual(turned.west.size, [model.size[2], model.size[1], model.size[0]]);
  const mean = (voxels, axis) => voxels.reduce((sum, voxel) => sum + voxel[axis], 0) / voxels.length;
  const of = (facing, part) => turned[facing].voxels.filter(voxel => voxel[4] === part);
  assert.ok(mean(of("west", "sica"), 2) > mean(of("west", "torso"), 2), "the weapon must be on the camera's side");
  // Facing west his front is at low x; facing east, at high x.
  assert.ok(mean(of("west", "sica"), 0) < mean(of("east", "sica"), 0));
});

test("stations by role (owner decision, 2 December), and a gladiator type for each", () => {
  assert.equal(room.stationKind("hub"), "tribunal");
  for (const agent of ["ticket-specialist", "jira-specialist", "knowledge-specialist", "service-desk-specialist",
                       "developer-specialist", "atlassian-specialist", "brand-new-specialist"]) {
    assert.equal(room.stationKind(agent), "scribe", agent);
  }
  for (const agent of ["proxmox-specialist", "operations-specialist", "asset-specialist"]) {
    assert.equal(room.stationKind(agent), "forge", agent);
  }
  assert.equal(room.stationKind("networking-specialist"), "brazier");
  for (const agent of ["access-specialist", "account-specialist"]) assert.equal(room.stationKind(agent), "gate", agent);
  const types = {hub: "murmillo", "jira-specialist": "thraex", "proxmox-specialist": "secutor",
                 "networking-specialist": "retiarius", "access-specialist": "hoplomachus"};
  for (const [agent, type] of Object.entries(types)) assert.equal(room.gladiatorType(agent), type, agent);
});

test("the layout matches world.nim: barracks, stations, the sand yard with posts and the well", () => {
  const world = room.worldLayout(SEATS, 3);
  assert.deepEqual(world.tiles, {width: 9, height: 7});
  assert.deepEqual(world.floor, {width: 9 * room.TILE, depth: 7 * room.TILE});
  assert.deepEqual(world.stations.map(station => [station.agent, station.kind, station.tile.x, station.tile.y]),
                   [["hub", "tribunal", 1, 2], ["networking-specialist", "brazier", 4, 2],
                    ["proxmox-specialist", "forge", 7, 2]]);
  // One cell per agent along the back wall, two to a tile.
  assert.deepEqual(world.cells.map(cell => [cell.agent, cell.tile.x, cell.tile.y, cell.half]),
                   [["hub", 0, 0, 0], ["networking-specialist", 0, 0, 1], ["proxmox-specialist", 1, 0, 0]]);
  assert.equal(world.yard, 5);
  assert.deepEqual(world.posts.map(post => post.tile.x), [1, 4, 7]);
  assert.deepEqual(world.sands.map(sand => sand.tile.x), [2, 5]);
  assert.deepEqual(world.well.tile, {x: 8, y: 5});
  for (let y = 0; y < 7; y++) {
    for (let x = 0; x < 9; x++) {
      const station = world.stations.some(item => item.tile.x === x && item.tile.y === y);
      assert.equal(room.blocked(world, {x, y}), y === 0 || (y === 5 && x % 3 !== 0) || station, `${x},${y}`);
    }
  }
  assert.ok(room.blocked(world, {x: -1, y: 3}) && room.blocked(world, {x: 9, y: 3}) && room.blocked(world, {x: 3, y: 7}));
  // Thirteen agents on four columns: every cell still fits in the barracks row.
  const many = Array.from({length: 13}, (_, index) => ({agent: index ? `agent-${index}` : "hub", state: "sleeping"}));
  const big = room.worldLayout(many, 4);
  assert.deepEqual(big.tiles, {width: 12, height: 16});
  assert.equal(new Set(big.cells.map(cell => `${cell.tile.x}:${cell.half}`)).size, 13);
  assert.ok(big.cells.every(cell => cell.tile.y === 0 && cell.tile.x < big.tiles.width));
});

test("the furniture stays on the floor, inside its tiles, and never shares a cell", () => {
  for (const [seats, columns] of [[SEATS, 3], [SEATS.slice(0, 1), 1]]) {
    const world = room.worldLayout(seats, columns);
    const objects = room.furniture(world);
    const owners = new Map();
    for (const object of objects) {
      for (const cell of cellsOf(object)) {
        assert.ok(!owners.has(cell), `${object.kind} overlaps ${owners.get(cell)} at ${cell}`);
        owners.set(cell, object.kind);
      }
      for (const [x, y, z] of object.voxels) {
        assert.ok(x >= 0 && y >= 0 && z >= 0 && x < world.floor.width && z < world.floor.depth,
                  `${object.kind} leaves the floor at ${x},${y},${z}`);
      }
    }
    const count = kind => objects.filter(object => object.kind === kind).length;
    assert.equal(count("station"), seats.length);
    // Every agent has his cell; spare cots fill the rest of the back row.
    assert.equal(count("cot"), world.tiles.width * 2);
    for (const cell of world.cells) assert.equal(objects.filter(o => o.kind === "cot" && o.agent === cell.agent).length, 1);
    assert.equal(count("post"), world.posts.length);
    assert.equal(count("well"), 1);
    assert.ok(count("pillar") >= 2 && count("partition") >= 1);
    for (const object of objects.filter(item => item.kind === "station")) {
      const station = world.stations.find(item => item.agent === object.agent);
      for (const [x, , z] of object.voxels) {
        assert.ok(Math.floor(x / room.TILE) === station.tile.x && Math.floor(z / room.TILE) === station.tile.y);
      }
    }
    // The fires: the colonnade's torches always burn; a station's fire only while its agent is awake.
    const fires = room.fires(world, new Set(["hub"]), 0);
    assert.ok(fires.some(fire => fire.agent === "hub") && fires.some(fire => fire.kind === "torch"));
    assert.ok(!fires.some(fire => fire.agent && fire.agent !== "hub"));
    for (const fire of fires) {
      for (const voxel of fire.voxels) {
        assert.ok(room.UNLIT_PARTS.includes(voxel[4]));
        assert.ok(!owners.has(voxel.slice(0, 3).join(",")), `a ${fire.kind} fire overlaps furniture`);
      }
    }
  }
});

test("a point on the floor names its tile, and anything outside the floor names none", () => {
  const world = room.worldLayout(SEATS, 3);
  assert.deepEqual(room.tileAt(world, 0, 0), {x: 0, y: 0});
  assert.deepEqual(room.tileAt(world, room.TILE * 4 + 3, room.TILE * 2 + 19), {x: 4, y: 2});
  assert.equal(room.tileAt(world, -1, 5), null);
  assert.equal(room.tileAt(world, world.floor.width, 5), null);
  assert.equal(room.tileAt(world, 5, world.floor.depth), null);
});
