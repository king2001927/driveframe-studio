export const DESIGN_VERSION = 1;

// 燃油车卡片：油量 / 水温 / 胎压 / 车辆状态 / 本次行程
export const CARD_CATALOG = [
  { id: 'fuel', name: '油量', value: '63%', detail: '40.9 L / 65 L', icon: '⛽' },
  { id: 'coolant', name: '水温', value: '88°', detail: '正常工作区间', icon: '◎' },
  { id: 'tyres', name: '四轮胎压', value: '2.3–2.4', detail: '单位 bar', icon: '◍' },
  { id: 'status', name: '车辆状态', value: '已锁定', detail: '车门已关闭', icon: '◇' },
  { id: 'trip', name: '本次行程', value: '18.6 km', detail: '平均油耗 9.6 L/100km', icon: '↗' },
];

export const SHORTCUT_CATALOG = [
  { id: 'lock', label: '锁车', glyph: '▣' },
  { id: 'climate', label: '空调', glyph: '❄' },
  { id: 'locate', label: '寻车', glyph: '⌖' },
  { id: 'trunk', label: '尾门', glyph: '⌑' },
];

// 强调色按纸感调色板给，避免荧光感破坏米白底
export const ACCENTS = {
  pine: '#172f25',
  moss: '#4f6b3a',
  fuel: '#8a6231',
  slate: '#3b4a45',
};

export const ACCENT_NAMES = { pine: '松绿', moss: '苔绿', fuel: '燃油棕', slate: '石墨' };

export function createDefaultDesign() {
  return {
    version: DESIGN_VERSION,
    profile: { name: '暮影 MG7', subtitle: '2.0T 燃油 · 手自一体', plate: '沪·DF 0526' },
    appearance: { mode: 'light', accent: 'pine', density: 1, radius: 22, scale: 1 },
    cards: CARD_CATALOG.map((card, index) => ({ id: card.id, visible: index < 4 })),
    shortcuts: SHORTCUT_CATALOG.map(item => ({ id: item.id, visible: true })),
  };
}

export function normalizeDesign(input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new Error('方案必须是 JSON 对象');
  const design = input.design ?? input;
  if (design.version !== DESIGN_VERSION) throw new Error(`不支持的方案版本：${design.version ?? '未填写'}`);
  const base = createDefaultDesign();
  const name = design.profile?.name;
  const subtitle = design.profile?.subtitle;
  const plate = design.profile?.plate;
  if (name !== undefined && (typeof name !== 'string' || name.length > 32)) throw new Error('车辆名称需为 32 字以内文本');
  if (subtitle !== undefined && (typeof subtitle !== 'string' || subtitle.length > 48)) throw new Error('车辆描述需为 48 字以内文本');
  if (plate !== undefined && (typeof plate !== 'string' || plate.length > 16)) throw new Error('车牌需为 16 字以内文本');
  Object.assign(base.profile, {
    name: name ?? base.profile.name,
    subtitle: subtitle ?? base.profile.subtitle,
    plate: plate ?? base.profile.plate,
  });
  const appearance = design.appearance ?? {};
  if (!['dark', 'light'].includes(appearance.mode ?? base.appearance.mode)) throw new Error('外观模式无效');
  if (!Object.prototype.hasOwnProperty.call(ACCENTS, appearance.accent ?? base.appearance.accent)) throw new Error('主题色无效');
  for (const [key, min, max] of [['density', 0.8, 1.2], ['radius', 12, 32], ['scale', 0.9, 1.1]]) {
    const value = appearance[key] ?? base.appearance[key];
    if (!Number.isFinite(value) || value < min || value > max) throw new Error(`${key} 超出范围`);
    base.appearance[key] = value;
  }
  base.appearance.mode = appearance.mode ?? base.appearance.mode;
  base.appearance.accent = appearance.accent ?? base.appearance.accent;
  for (const group of ['cards', 'shortcuts']) {
    if (design[group] === undefined) continue;
    if (!Array.isArray(design[group])) throw new Error(`${group} 必须是数组`);
    const allowed = group === 'cards' ? CARD_CATALOG : SHORTCUT_CATALOG;
    const ids = design[group].map(item => item?.id);
    if (ids.length !== allowed.length || new Set(ids).size !== allowed.length || ids.some(id => !allowed.some(item => item.id === id))) throw new Error(`${group} 项目不完整或含未知项目`);
    base[group] = design[group].map(item => ({ id: item.id, visible: Boolean(item.visible) }));
  }
  return base;
}

export function moveItem(items, id, direction) {
  const from = items.findIndex(item => item.id === id);
  if (from < 0 || !['up', 'down'].includes(direction)) return items;
  const to = from + (direction === 'up' ? -1 : 1);
  if (to < 0 || to >= items.length) return items;
  const next = items.slice();
  [next[from], next[to]] = [next[to], next[from]];
  return next;
}