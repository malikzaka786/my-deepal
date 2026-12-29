import test from 'node:test';
import assert from 'node:assert/strict';
import * as mod from 'node:module';
import { buildState } from '../src/state.mjs';
import DeepalClient from '../src/deepal/DeepalClient.js';
import { live, rest, NOW } from './fixtures.mjs';

const doors = driver => ({ driver, passenger: !driver, rearLeft: false, rearRight: true });

test('the vehicle list gives the drive side, and anything else is unknown', async () => {
  const client = new DeepalClient();
  for (const [value, side] of [['RHD','right'],['rhd','right'],['LHD','left'],['',null],[undefined,null],[1,null]]) {
    client._authed = async () => [{ carId:'fixture', driveSeatPosition:value }];
    assert.equal((await client.getVehicles())[0].driveSide, side);
  }
});

test('live doors are roles, and only a right-hand-drive cloud snapshot is swapped into roles', () => {
  const opened = { ...live(), doorsOpen: doors(true) };
  const snapshot = { ...rest(), doorsOpen: doors(true) }; // the left front door
  for (const driveSide of ['right','left',null,undefined]) {
    assert.deepEqual(buildState({ live:opened, rest:snapshot, now:NOW, driveSide }).openings.doors, doors(true));
    assert.deepEqual(buildState({ rest:snapshot, now:NOW, driveSide }).openings.doors, doors(driveSide !== 'right'));
  }
});

test('a car saved before this field learns its side once, and a failure never stops the read', { skip: !mod.registerHooks }, async t => {
  const hook = mod.registerHooks({
    resolve: (spec, context, next) => spec === 'cloudflare:workers' ? {
      url:'data:text/javascript,export class DurableObject { constructor(ctx,env){this.ctx=ctx;this.env=env} }', shortCircuit:true,
    } : next(spec, context),
  });
  t.after(() => hook.deregister());
  const { Car } = await import('../src/car.mjs');
  const storage = new Map([['vehicle',{ carId:'fixture', nickName:'Mine' }],['meta',{ session:'ok' }],['functions',{ codes:[], nextAt:9e9 }]]);
  const car = new Car({ storage:{
    get: async key => storage.get(key),
    put: async (key, value) => { for (const [k,v] of typeof key === 'string' ? [[key,value]] : Object.entries(key)) storage.set(k,v); },
    setAlarm: async () => {}, getAlarm: async () => null, transaction: async fn => fn(car.store),
  } }, { COUNTRY:'PK', ENVIRONMENT:'release_ase' });
  let lists = 0, answer = () => { throw new Error('unavailable'); };
  car.client = async () => ({ getVehicles: async () => { lists++; return answer(); }, getRestCondition: async () => rest() });
  car.updateActivity = async () => {};
  car.notify = async () => {};

  await car.poll();
  assert.ok(storage.get('state'), 'the read went on');
  assert.equal(storage.get('meta').session, 'ok');
  assert.equal(storage.get('vehicle').driveSide, undefined);

  answer = () => [{ carId:'other', driveSide:'left' }, { carId:'fixture', driveSide:'right' }];
  await car.poll();
  assert.deepEqual(storage.get('vehicle'), { carId:'fixture', nickName:'Mine', driveSide:'right' });
  assert.equal((await car.getState()).vehicle.driveSide, 'right');
  await car.poll();
  assert.equal(lists, 2);

  // An account that never reports a side is asked only once.
  storage.set('vehicle', { carId:'fixture' });
  answer = () => [{ carId:'fixture', driveSide:null }];
  await car.poll();
  await car.poll();
  assert.equal(lists, 3);
});
