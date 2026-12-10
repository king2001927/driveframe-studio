import test from 'node:test';
import assert from 'node:assert/strict';
import { ACCENTS, CARD_CATALOG, SHORTCUT_CATALOG, createDefaultDesign, normalizeDesign, moveItem } from '../src/model.js';

test('defaults have the supported schema and catalog entries', () => {
  const design = createDefaultDesign();
  assert.equal(design.version, 1);
  assert.equal(design.cards.length, CARD_CATALOG.length);
  assert.equal(design.shortcuts.length, SHORTCUT_CATALOG.length);
  assert.equal(design.cards.filter(item => item.visible).length, 4);
});

test('normalizes an exported wrapper and preserves design settings', () => {
  const source = createDefaultDesign();
  source.profile.name = 'Roadster';
  source.appearance.accent = 'moss';
  source.appearance.radius = 30;
  source.cards[0].visible = false;
  const result = normalizeDesign({ app: 'Driveframe Studio', design: source });
  assert.equal(result.profile.name, 'Roadster');
  assert.equal(result.appearance.accent, 'moss');
  assert.equal(result.appearance.radius, 30);
  assert.equal(result.cards[0].visible, false);
});

test('fills omitted optional fields from defaults', () => {
  const result = normalizeDesign({ version: 1, profile: { name: 'City EV' } });
  assert.equal(result.profile.name, 'City EV');
  assert.equal(result.profile.subtitle, createDefaultDesign().profile.subtitle);
  assert.equal(result.cards.length, CARD_CATALOG.length);
});

test('rejects invalid root, version, mode and accent', () => {
  assert.throws(() => normalizeDesign(null), /JSON 对象/);
  assert.throws(() => normalizeDesign({ version: 9 }), /版本/);
  assert.throws(() => normalizeDesign({ version: 1, appearance: { mode: 'auto' } }), /模式/);
  assert.throws(() => normalizeDesign({ version: 1, appearance: { accent: 'unknown' } }), /主题色/);
  assert.equal(Object.keys(ACCENTS).length, 4);
});

test('rejects out-of-range values and invalid profile text', () => {
  assert.throws(() => normalizeDesign({ version: 1, appearance: { radius: 99 } }), /radius/);
  assert.throws(() => normalizeDesign({ version: 1, appearance: { density: 0.1 } }), /density/);
  assert.throws(() => normalizeDesign({ version: 1, profile: { name: 'x'.repeat(33) } }), /车辆名称/);
});

test('rejects duplicate and unknown card or shortcut IDs', () => {
  const duplicate = createDefaultDesign();
  duplicate.cards[1].id = duplicate.cards[0].id;
  assert.throws(() => normalizeDesign(duplicate), /不完整或含未知项目/);
  const unknown = createDefaultDesign();
  unknown.shortcuts[0].id = 'unlock-everything';
  assert.throws(() => normalizeDesign(unknown), /不完整或含未知项目/);
});

test('reorders without mutating source and respects boundaries', () => {
  const source = createDefaultDesign().cards;
  const down = moveItem(source, source[0].id, 'down');
  assert.equal(down[0].id, source[1].id);
  assert.equal(source[0].id, 'fuel');
  assert.equal(moveItem(source, source[0].id, 'up'), source);
  assert.equal(moveItem(source, 'missing', 'down'), source);
});

test('returns same list for invalid direction', () => {
  const list = createDefaultDesign().shortcuts;
  assert.equal(moveItem(list, list[0].id, 'left'), list);
});
