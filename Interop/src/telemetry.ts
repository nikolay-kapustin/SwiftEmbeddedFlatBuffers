// The official side of the exchange: Telemetry messages built and read with
// the classes of `flatc --ts` and the npm package `flatbuffers`. Expected
// values are those of Interop/fixtures/telemetry.json and
// telemetry_minimal.json, written out here independently of Swift.
import * as assert from 'node:assert/strict';
import * as flatbuffers from 'flatbuffers';
import { Alarm } from '../generated/telemetry/alarm.js';
import { Calibration } from '../generated/telemetry/calibration.js';
import { Device } from '../generated/telemetry/device.js';
import { Event } from '../generated/telemetry/event.js';
import { Frame } from '../generated/telemetry/frame.js';
import { Mode } from '../generated/telemetry/mode.js';
import { Reading } from '../generated/telemetry/reading.js';
import { Stamp } from '../generated/telemetry/stamp.js';
import { Vec3 } from '../generated/telemetry/vec3.js';

export const messages = ['telemetry', 'telemetry_minimal'] as const;
export type Message = (typeof messages)[number];

const I64_MIN = -(2n ** 63n);
const U64_MAX = 2n ** 64n - 1n;
const utf8 = (text: string) => Array.from(new TextEncoder().encode(text));

// MARK: building

function device(b: flatbuffers.Builder, name: string, serial: bigint, parent = 0): number {
  const text = b.createString(name);
  Device.startDevice(b);
  Device.addName(b, text);
  Device.addSerial(b, serial);
  if (parent !== 0) Device.addParent(b, parent);
  return Device.endDevice(b);
}

function reading(b: flatbuffers.Builder, sensor: number, value: number, label?: string): number {
  const text = label === undefined ? 0 : b.createString(label);
  Reading.startReading(b);
  Reading.addSensor(b, sensor);
  Reading.addValue(b, value);
  if (text !== 0) Reading.addLabel(b, text);
  return Reading.endReading(b);
}

/** The finished bytes of `message`, from the official builder. */
export function build(message: Message): Uint8Array {
  const b = new flatbuffers.Builder(64);
  if (message === 'telemetry_minimal') {
    const event = reading(b, 7, 0);
    const only = device(b, '', 0n);
    Frame.startFrame(b);
    Frame.addDevice(b, only);
    Frame.addEventType(b, Event.Reading);
    Frame.addEvent(b, event);
    Frame.finishFrameBuffer(b, Frame.endFrame(b));
    return b.asUint8Array();
  }
  const name = b.createString('probe-α');
  const tags = Frame.createTagsVector(b, ['', 'a\0b', '日本'].map((t) => b.createString(t)));
  const samples = Frame.createSamplesVector(b, [-32768, 0, 32767]);
  Frame.startPathVector(b, 2);
  Vec3.createVec3(b, -1, 1, 3.5);
  Vec3.createVec3(b, 0, 0, 0);
  const path = b.endVector();
  const readings = Frame.createReadingsVector(
    b, [reading(b, 1, 20.5, 't'), reading(b, 2, -0.0), reading(b, 3, 1e300, '')]);
  const gateway = device(b, 'gw', 42n, device(b, 'root', 1n));
  const alarm = Alarm.createAlarm(b, 503, b.createString('overheat'));
  const calibration = Calibration.createCalibration(b, 0.5, 1);
  Frame.startFrame(b);
  Frame.addB(b, true);
  Frame.addI8(b, -128);
  Frame.addU8(b, 255);
  Frame.addI16(b, -32768);
  Frame.addU16(b, 65535);
  Frame.addI32(b, -2147483648);
  Frame.addU32(b, 4294967295);
  Frame.addI64(b, I64_MIN);
  Frame.addU64(b, U64_MAX);
  Frame.addF32(b, -0.0);
  Frame.addF64(b, 1.5);
  Frame.addMode(b, Mode.Fault);
  Frame.addLimit(b, 0);
  Frame.addBattery(b, 0);
  Frame.addStamp(b, Stamp.createStamp(b, 9007199254740993n, 999999999));
  Frame.addPosition(b, Vec3.createVec3(b, 1, -2.5, 0.125));
  Frame.addName(b, name);
  Frame.addTags(b, tags);
  Frame.addSamples(b, samples);
  Frame.addPath(b, path);
  Frame.addReadings(b, readings);
  Frame.addDevice(b, gateway);
  Frame.addEventType(b, Event.Alarm);
  Frame.addEvent(b, alarm);
  Frame.addCalibration(b, calibration);
  Frame.finishFrameBuffer(b, Frame.endFrame(b));
  return b.asUint8Array();
}

// MARK: reading

const bytes = (value: string | Uint8Array | null) =>
  value === null ? null : Array.from(value as Uint8Array);
const vec = (v: Vec3 | null) => (v === null ? null : [v.x(), v.y(), v.z()]);
const BYTES = flatbuffers.Encoding.UTF8_BYTES;

function readingModel(r: Reading) {
  return { sensor: r.sensor(), value: r.value(), label: bytes(r.label(BYTES)) };
}

function deviceModel(d: Device | null): object | null {
  if (d === null) return null;
  return { name: bytes(d.name(BYTES)), serial: d.serial(), parent: deviceModel(d.parent()) };
}

function eventModel(f: Frame): object | null {
  switch (f.eventType()) {
    case Event.NONE: return null;
    case Event.Reading: return { type: 'Reading', ...readingModel(f.event(new Reading()) as Reading) };
    case Event.Alarm: {
      const a = f.event(new Alarm()) as Alarm;
      return { type: 'Alarm', code: a.code(), message: bytes(a.message(BYTES)) };
    }
    default: return { type: f.eventType() };
  }
}

function list<T>(present: boolean, length: number, at: (i: number) => T): T[] | null {
  return present ? Array.from({ length }, (_, i) => at(i)) : null;
}

/** Every value of a message, presence kept apart from emptiness. */
export function model(data: Uint8Array) {
  const bb = new flatbuffers.ByteBuffer(data);
  assert.ok(Frame.bufferHasIdentifier(bb), 'file identifier');
  const f = Frame.getRootAsFrame(bb);
  const has = (slot: number) => bb.__offset(f.bb_pos, 4 + 2 * slot) !== 0;
  const s = f.stamp();
  const c = f.calibration();
  return {
    b: f.b(), i8: f.i8(), u8: f.u8(), i16: f.i16(), u16: f.u16(), i32: f.i32(), u32: f.u32(),
    i64: f.i64(), u64: f.u64(), f32: f.f32(), f64: f.f64(),
    mode: f.mode(), limit: f.limit(), battery: f.battery(),
    stamp: s === null ? null : { seconds: s.seconds(), nanos: s.nanos() },
    position: vec(f.position()),
    name: bytes(f.name(BYTES)),
    tags: list(has(17), f.tagsLength(), (i) => bytes(f.tags(i, BYTES) as Uint8Array)),
    samples: list(has(18), f.samplesLength(), (i) => f.samples(i)),
    path: list(has(19), f.pathLength(), (i) => vec(f.path(i))),
    readings: list(has(20), f.readingsLength(), (i) => readingModel(f.readings(i) as Reading)),
    device: deviceModel(f.device()),
    event: eventModel(f),
    calibration: c === null ? null : { offset: c.offset(), gain: c.gain() },
  };
}

/** `negativeZero`: false for a writer that drops −0.0 as equal to 0 (flatc, JS). */
function expected(message: Message, negativeZero: boolean): ReturnType<typeof model> {
  const zero = negativeZero ? -0 : 0;
  if (message === 'telemetry_minimal') {
    return {
      b: false, i8: 0, u8: 0, i16: 0, u16: 0, i32: 0, u32: 0, i64: 0n, u64: 0n, f32: 0, f64: 0,
      mode: Mode.Active, limit: 100, battery: null, stamp: null, position: null, name: null,
      tags: null, samples: null, path: null, readings: null,
      device: { name: [], serial: 0n, parent: null },
      event: { type: 'Reading', sensor: 7, value: 0, label: null }, calibration: null,
    };
  }
  return {
    b: true, i8: -128, u8: 255, i16: -32768, u16: 65535, i32: -2147483648, u32: 4294967295,
    i64: I64_MIN, u64: U64_MAX, f32: zero, f64: 1.5, mode: Mode.Fault, limit: 0, battery: 0,
    stamp: { seconds: 9007199254740993n, nanos: 999999999 }, position: [1, -2.5, 0.125],
    name: utf8('probe-α'), tags: [[], [0x61, 0, 0x62], utf8('日本')], samples: [-32768, 0, 32767],
    path: [[0, 0, 0], [-1, 1, 3.5]],
    readings: [{ sensor: 1, value: 20.5, label: utf8('t') }, { sensor: 2, value: zero, label: null },
               { sensor: 3, value: 1e300, label: [] }],
    device: { name: utf8('gw'), serial: 42n, parent: { name: utf8('root'), serial: 1n, parent: null } },
    event: { type: 'Alarm', code: 503, message: utf8('overheat') },
    calibration: { offset: 0.5, gain: 1 },
  };
}

/**
 * Reads `data` with the official code and compares every value. Strict
 * deepEqual uses Object.is, so −0 and 0 differ. Repeated on a subrange of a
 * larger array with a non-zero byteOffset.
 */
export function check(message: Message, data: Uint8Array, writer: 'swift' | 'official'): void {
  const want = expected(message, writer === 'swift');
  assert.deepEqual(model(data), want, `${message} from ${writer}`);
  const larger = new Uint8Array(data.length + 24).fill(0xee);
  larger.set(data, 8);
  const part = larger.subarray(8, 8 + data.length);
  assert.equal(part.byteOffset, 8);
  assert.deepEqual(model(part), want, `${message} from ${writer}, subrange`);
}
