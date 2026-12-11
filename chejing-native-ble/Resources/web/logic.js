/* Energy calculation adapted from 杨家三郎 / MG Linker under Apache-2.0.
 * Source: https://gitee.com/yangyachao-X/mg-linker (4c12c871b9802a2cb3b11c94aa52f7ac49ece4a2)
 * Changes: JS port, validated inputs, reject charging/refueling segments, separate units by powertrain.
 * See THIRD_PARTY_NOTICES.md and LICENSES/Apache-2.0.txt. */
(function (root) {
  'use strict';
  const validPct = value => Number.isFinite(value) && value >= 0 && value <= 100;
  const capacity = value => Number.isFinite(value) && value > 0;

  function calculateEnergy(previous, current, capacities, powertrain) {
    if (!previous || !current || !capacities || !['bev', 'phev', 'ice'].includes(powertrain)) return null;
    if (![previous.odometerKm, current.odometerKm].every(x => Number.isFinite(x) && x >= 0)) return null;
    const distanceKm = current.odometerKm - previous.odometerKm;
    if (distanceKm <= 5) return null; // As in upstream: a segment must exceed 5 km.
    const consumption = (field, totalCapacity) => {
      const before = previous[field], after = current[field];
      if (!validPct(before) || !validPct(after) || before < after || !capacity(totalCapacity)) return null;
      const result = ((before - after) / distanceKm) * totalCapacity;
      return Number.isFinite(result) ? result : null;
    };
    const kWhPer100Km = powertrain === 'ice' ? null : consumption('batteryPct', capacities.batteryKWh);
    const litersPer100Km = powertrain === 'bev' ? null : consumption('fuelPct', capacities.tankLiters);
    if ((powertrain !== 'ice' && kWhPer100Km === null) || (powertrain !== 'bev' && litersPer100Km === null)) return null;
    const equivalent = powertrain === 'phev' ? litersPer100Km + kWhPer100Km * 0.31 : null;
    if (equivalent !== null && !Number.isFinite(equivalent)) return null;
    return { distanceKm, kWhPer100Km, litersPer100Km, fuelEquivalentPer100Km: equivalent };
  }

  const demoVehicles = [
    { id: 'mg7', name: '暮影 / MG7', brand: '名爵', model: 'MG7', powertrain: 'ice', rangeKm: 428, batteryPct: null, fuelPct: 63, locked: true, doorsClosed: true, tirePressureBar: [2.3, 2.4, 2.3, 2.4], snapshot: { odometerKm: 16318, fuelPct: 63, batteryPct: null }, previousSnapshot: { odometerKm: 16238, fuelPct: 74, batteryPct: null }, tankLiters: 65, batteryKWh: null, updatedLabel: 'MG7 燃油 · 演示快照' }
  ];
  function freezeTree(obj) {
    if (obj && typeof obj === 'object') {
      for (const value of Object.values(obj)) freezeTree(value);
      Object.freeze(obj);
    }
    return obj;
  }
  const vehicleById = id => demoVehicles.find(v => v.id === id) || demoVehicles[0];
  const api = Object.freeze({ demoVehicles: freezeTree(demoVehicles), calculateEnergy, vehicleById });
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.MGFusion = api;
})(globalThis);
