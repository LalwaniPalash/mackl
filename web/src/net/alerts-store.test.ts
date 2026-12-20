/// <reference types="node" />
import { expect, test } from 'vitest';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';

const context: { self: Record<string, any> } = { self: {} };
vm.runInNewContext(readFileSync(new URL('../../public/alerts-store.js', import.meta.url), 'utf8'), context);
const alerts = context.self.MacklAlerts;
test('stores three alerts and totals/clears Macs', () => {
  let db: any = {};
  for (let i = 1; i <= 4; i++) db = alerts.addAlert(db, { mac: { id: 'a' }, title: `${i}`, body: '', ts: i });
  db = alerts.addAlert(db, { mac: { id: 'b' }, title: 'b', body: '', ts: 5 });
  expect(db.a.count).toBe(4); expect(db.a.alerts.map((item: any) => item.title)).toEqual(['4', '3', '2']);
  expect(alerts.total(db)).toBe(5); expect(alerts.clearMac(db, 'a').a.count).toBe(0);
});
