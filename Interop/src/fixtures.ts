// The official side for the smaller schemas: Sample, Fields, Item V1/V2,
// Collections, Envelope V1/V2 and UnionVector. Expected values are those of the JSON files
// in Interop/fixtures, written out here independently of Swift.
import * as assert from 'node:assert/strict';
import * as flatbuffers from 'flatbuffers';
import { Collections } from '../generated/Collections/fixtures/collections.js';
import { Item as CollectionItem } from '../generated/Collections/fixtures/item.js';
import { Mixed } from '../generated/Collections/fixtures/mixed.js';
import { Nested } from '../generated/Collections/fixtures/nested.js';
import { Padded } from '../generated/Collections/fixtures/padded.js';
import { Vec3 } from '../generated/Collections/fixtures/vec3.js';
import { Wide } from '../generated/Collections/fixtures/wide.js';
import { Envelope as EnvelopeV1 } from '../generated/EnvelopeV1/evolution-envelope/envelope.js';
import { Ping as PingV1 } from '../generated/EnvelopeV1/evolution-envelope/ping.js';
import { Envelope as EnvelopeV2 } from '../generated/EnvelopeV2/evolution-envelope/envelope.js';
import { Level } from '../generated/EnvelopeV2/evolution-envelope/level.js';
import { Message } from '../generated/EnvelopeV2/evolution-envelope/message.js';
import { Ping } from '../generated/EnvelopeV2/evolution-envelope/ping.js';
import { Pong } from '../generated/EnvelopeV2/evolution-envelope/pong.js';
import { Fields } from '../generated/Fields/fixtures/fields.js';
import { Item as ItemV1 } from '../generated/ItemV1/evolution/item.js';
import { Item as ItemV2 } from '../generated/ItemV2/evolution/item.js';
import { Sample } from '../generated/Sample/sample.js';
import { Label } from '../generated/UnionVector/uv/label.js';
import { Point } from '../generated/UnionVector/uv/point.js';
import { Scene } from '../generated/UnionVector/uv/scene.js';
import { Shape } from '../generated/UnionVector/uv/shape.js';
import {
  bytes, compare, float, I64_MIN, list, negativeZero, U64_MAX, utf8, type Float, type MessageCase,
} from './common.js';

const BYTES = flatbuffers.Encoding.UTF8_BYTES;

interface Root<T> {
  getRoot(bb: flatbuffers.ByteBuffer): T;
  getPrefixed(bb: flatbuffers.ByteBuffer): T;
  hasIdentifier(bb: flatbuffers.ByteBuffer): boolean;
}

/** Opens a message and checks its identifier and, if any, its size prefix. */
function open<T>(data: Uint8Array, root: Root<T>, prefixed: boolean): T {
  const bb = new flatbuffers.ByteBuffer(data);
  if (prefixed) assert.equal(bb.readUint32(0), data.length - 4, 'size prefix');
  // The generated prefixed accessor leaves the position behind the prefix.
  const table = prefixed ? root.getPrefixed(bb) : root.getRoot(bb);
  assert.ok(root.hasIdentifier(bb), 'file identifier');
  return table;
}

// MARK: Sample.fbs

const sampleRoot: Root<Sample> = {
  getRoot: (bb) => Sample.getRootAsSample(bb),
  getPrefixed: (bb) => Sample.getSizePrefixedRootAsSample(bb),
  hasIdentifier: (bb) => Sample.bufferHasIdentifier(bb),
};

function sample(prefixed: boolean): MessageCase {
  return {
    build() {
      const b = new flatbuffers.Builder(16);
      const root = Sample.createSample(b, 42);
      if (prefixed) Sample.finishSizePrefixedSampleBuffer(b, root);
      else Sample.finishSampleBuffer(b, root);
      return b.asUint8Array();
    },
    check(data) {
      compare('sample', data, (d) => open(d, sampleRoot, prefixed).value(), 42);
    },
  };
}

// MARK: Fields.fbs

const fieldsRoot: Root<Fields> = {
  getRoot: (bb) => Fields.getRootAsFields(bb),
  getPrefixed: (bb) => Fields.getSizePrefixedRootAsFields(bb),
  hasIdentifier: (bb) => Fields.bufferHasIdentifier(bb),
};

interface FieldsModel {
  b: boolean; i8: number; u8: number; i16: number; u16: number; i32: number; u32: number;
  i64: bigint; u64: bigint; f32: Float; f64: Float; seven: number; maybe: number | null;
  child: FieldsModel | null; other: FieldsModel | null;
}

function fieldsModel(f: Fields | null): FieldsModel | null {
  if (f === null) return null;
  const has = (slot: number) => f.bb!.__offset(f.bb_pos, 4 + 2 * slot) !== 0;
  return {
    b: f.b(), i8: f.i8(), u8: f.u8(), i16: f.i16(), u16: f.u16(), i32: f.i32(), u32: f.u32(),
    i64: f.i64(), u64: f.u64(), f32: float(has(9), f.f32()), f64: float(has(10), f.f64()), seven: f.seven(), maybe: f.maybe(),
    child: fieldsModel(f.child()), other: fieldsModel(f.other()),
  };
}

const noFields: FieldsModel = {
  b: false, i8: 0, u8: 0, i16: 0, u16: 0, i32: 0, u32: 0, i64: 0n, u64: 0n, f32: 'default', f64: 'default',
  seven: 7, maybe: null, child: null, other: null,
};

const fieldsValues: MessageCase = {
  build() {
    const b = new flatbuffers.Builder(64);
    const small = () => {
      Fields.startFields(b);
      Fields.addI32(b, 42);
      return Fields.endFields(b);
    };
    const child = small();
    const other = small();
    Fields.startFields(b);
    Fields.addB(b, true);
    Fields.addI8(b, -128);
    Fields.addU8(b, 255);
    Fields.addI16(b, -32768);
    Fields.addU16(b, 42);
    Fields.addI32(b, -2147483648);
    Fields.addU32(b, 4294967295);
    Fields.addI64(b, I64_MIN);
    Fields.addU64(b, U64_MAX);
    Fields.addF32(b, 24.5);
    Fields.addF64(b, -0.0);
    Fields.addSeven(b, 7);
    Fields.addMaybe(b, 0);
    Fields.addChild(b, child);
    Fields.addOther(b, other);
    Fields.finishFieldsBuffer(b, Fields.endFields(b));
    return b.asUint8Array();
  },
  check(data, writer) {
    const small = { ...noFields, i32: 42 };
    const seen = open(new Uint8Array(data), fieldsRoot, false);
    const f64 = float(seen.bb!.__offset(seen.bb_pos, 24) !== 0, seen.f64());
    compare<FieldsModel | null>('fields_values', data, (d) => fieldsModel(open(d, fieldsRoot, false)), {
      b: true, i8: -128, u8: 255, i16: -32768, u16: 42, i32: -2147483648, u32: 4294967295,
      i64: I64_MIN, u64: U64_MAX, f32: 24.5, f64: negativeZero(f64, writer), seven: 7, maybe: 0,
      child: small, other: small,
    });
  },
};

const fieldsEmpty: MessageCase = {
  build() {
    const b = new flatbuffers.Builder(16);
    Fields.startFields(b);
    Fields.finishFieldsBuffer(b, Fields.endFields(b));
    return b.asUint8Array();
  },
  check(data) {
    compare<FieldsModel | null>(
      'fields_empty', data, (d) => fieldsModel(open(d, fieldsRoot, false)), noFields);
  },
};

// MARK: Evolution/ItemV1.fbs, ItemV2.fbs: each version reads both messages

const itemV1Root: Root<ItemV1> = {
  getRoot: (bb) => ItemV1.getRootAsItem(bb),
  getPrefixed: (bb) => ItemV1.getSizePrefixedRootAsItem(bb),
  hasIdentifier: (bb) => ItemV1.bufferHasIdentifier(bb),
};
const itemV2Root: Root<ItemV2> = {
  getRoot: (bb) => ItemV2.getRootAsItem(bb),
  getPrefixed: (bb) => ItemV2.getSizePrefixedRootAsItem(bb),
  hasIdentifier: (bb) => ItemV2.bufferHasIdentifier(bb),
};

interface ItemModel { a: number; b: number; c: number; d: number | null; e: ItemModel | null }

function itemModel(t: ItemV2 | null): ItemModel | null {
  return t === null ? null : { a: t.a(), b: t.b(), c: t.c(), d: t.d(), e: itemModel(t.e()) };
}

function checkItem(label: string, data: Uint8Array, want: ItemModel): void {
  compare<ItemModel | null>(`${label} read by V2`, data, (d) => itemModel(open(d, itemV2Root, false)), want);
  compare(`${label} read by V1`, data, (d) => {
    const t = open(d, itemV1Root, false);
    return { a: t.a(), b: t.b() };
  }, { a: want.a, b: want.b });
}

const itemV1: MessageCase = {
  build() {
    const b = new flatbuffers.Builder(16);
    ItemV1.finishItemBuffer(b, ItemV1.createItem(b, 1, 2));
    return b.asUint8Array();
  },
  check(data) {
    checkItem('item_v1', data, { a: 1, b: 2, c: 7, d: null, e: null });
  },
};

const itemV2: MessageCase = {
  build() {
    const b = new flatbuffers.Builder(16);
    ItemV2.startItem(b);
    ItemV2.addA(b, 6);
    const e = ItemV2.endItem(b);
    ItemV2.startItem(b);
    ItemV2.addA(b, 3);
    ItemV2.addB(b, 4);
    ItemV2.addC(b, -5);
    ItemV2.addD(b, 0);
    ItemV2.addE(b, e);
    ItemV2.finishItemBuffer(b, ItemV2.endItem(b));
    return b.asUint8Array();
  },
  check(data) {
    checkItem('item_v2', data,
      { a: 3, b: 4, c: -5, d: 0, e: { a: 6, b: 0, c: 7, d: null, e: null } });
  },
};

// MARK: Collections.fbs

const collectionsRoot: Root<Collections> = {
  getRoot: (bb) => Collections.getRootAsCollections(bb),
  getPrefixed: (bb) => Collections.getSizePrefixedRootAsCollections(bb),
  hasIdentifier: (bb) => Collections.bufferHasIdentifier(bb),
};

const mixedModel = (m: Mixed | null) => (m === null ? null : [m.a(), m.b(), m.c()]);

function wideModel(w: Wide | null) {
  if (w === null) return null;
  assert.equal(w.bb_pos % 16, 0, 'force_align: 16');
  return [w.v(), w.k()];
}

function nestedModel(n: Nested | null) {
  return n === null ? null : { m: mixedModel(n.m()), tag: n.tag(), arr: [0, 1, 2].map((i) => n.arr(i)) };
}

function collectionsModel(c: Collections) {
  const has = (slot: number) => c.bb!.__offset(c.bb_pos, 4 + 2 * slot) !== 0;
  const i16s = c.i16sArray();
  const f64s = c.f64sArray();
  return {
    name: bytes(c.name(BYTES)), empty: bytes(c.empty(BYTES)), nul: bytes(c.nul(BYTES)),
    multi: bytes(c.multi(BYTES)), multiText: c.multi(), missing: c.missing(BYTES),
    u8s: list(has(4), c.u8sLength(), (i) => c.u8s(i)),
    i16s: list(has(5), c.i16sLength(), (i) => c.i16s(i)),
    u64s: list(has(6), c.u64sLength(), (i) => c.u64s(i)),
    emptyU64s: list(has(7), c.emptyU64sLength(), (i) => c.emptyU64s(i)),
    f64s: list(has(8), c.f64sLength(), (i) => c.f64s(i)),
    bools: list(has(9), c.boolsLength(), (i) => c.bools(i)),
    names: list(has(10), c.namesLength(), (i) => bytes(c.names(i, BYTES))),
    items: list(has(11), c.itemsLength(), (i) => {
      const item = c.items(i)!;
      return { id: item.id(), name: bytes(item.name(BYTES)) };
    }),
    mixed: mixedModel(c.mixed()), nested: nestedModel(c.nested()), wide: wideModel(c.wide()),
    points: list(has(15), c.pointsLength(), (i) => {
      const p = c.points(i)!;
      return [p.x(), p.y(), p.z()];
    }),
    padded: list(has(16), c.paddedLength(), (i) => {
      const p = c.padded(i)!;
      return [p.u(), p.b()];
    }),
    wides: list(has(17), c.widesLength(), (i) => wideModel(c.wides(i))),
    missingVec: list(has(19), c.missingVecLength(), (i) => c.missingVec(i)),
    // Direct typed arrays throw on a misaligned vector.
    typedI16s: i16s === null ? null : Array.from(i16s),
    typedF64s: f64s === null ? null : Array.from(f64s),
  };
}

const multi = 'Привет, 世界 😀';

function collections(prefixed: boolean): MessageCase {
  return {
    build() {
      const b = new flatbuffers.Builder(64);
      const name = b.createString('FlatBuffers');
      const empty = b.createString('');
      const nul = b.createString('a\0b');
      const multiText = b.createString(multi);
      const u8s = Collections.createU8sVector(b, [0, 1, 127, 128, 255]);
      const i16s = Collections.createI16sVector(b, [-32768, -1, 0, 1, 32767]);
      const u64s = Collections.createU64sVector(b, [0n, 9007199254740993n, U64_MAX]);
      const emptyU64s = Collections.createEmptyU64sVector(b, []);
      const f64s = Collections.createF64sVector(b, [-0.0, 1.5, -2.25]);
      const bools = Collections.createBoolsVector(b, [true, false, true]);
      const names = Collections.createNamesVector(b, ['alpha', '', 'γ'].map((t) => b.createString(t)));
      const item = (id: number, text?: string) => {
        const offset = text === undefined ? 0 : b.createString(text);
        return CollectionItem.createItem(b, id, offset);
      };
      const items = Collections.createItemsVector(b, [item(1, 'one'), item(2), item(3, '')]);
      // Struct vectors are written last element first.
      Collections.startPointsVector(b, 2);
      Vec3.createVec3(b, -1.5, 0, 0.25);
      Vec3.createVec3(b, 1, 2, 3);
      const points = b.endVector();
      Collections.startPaddedVector(b, 3);
      Padded.createPadded(b, 5, 6);
      Padded.createPadded(b, 3, 4);
      Padded.createPadded(b, 1, 2);
      const padded = b.endVector();
      Collections.startWidesVector(b, 2);
      Wide.createWide(b, 2n, -2);
      Wide.createWide(b, 1n, 1);
      const wides = b.endVector();
      Collections.startCollections(b);
      Collections.addName(b, name);
      Collections.addEmpty(b, empty);
      Collections.addNul(b, nul);
      Collections.addMulti(b, multiText);
      Collections.addU8s(b, u8s);
      Collections.addI16s(b, i16s);
      Collections.addU64s(b, u64s);
      Collections.addEmptyU64s(b, emptyU64s);
      Collections.addF64s(b, f64s);
      Collections.addBools(b, bools);
      Collections.addNames(b, names);
      Collections.addItems(b, items);
      Collections.addMixed(b, Mixed.createMixed(b, 255, 4294967295, 65535));
      Collections.addNested(b, Nested.createNested(b, 1, 2, 3, -1, [10, 20, 30]));
      Collections.addWide(b, Wide.createWide(b, U64_MAX, -128));
      Collections.addPoints(b, points);
      Collections.addPadded(b, padded);
      Collections.addWides(b, wides);
      const root = Collections.endCollections(b);
      if (prefixed) Collections.finishSizePrefixedCollectionsBuffer(b, root);
      else Collections.finishCollectionsBuffer(b, root);
      return b.asUint8Array();
    },
    check(data) {
      compare<ReturnType<typeof collectionsModel>>(
        'collections', data, (d) => collectionsModel(open(d, collectionsRoot, prefixed)), {
          name: utf8('FlatBuffers'), empty: [], nul: [0x61, 0, 0x62], multi: utf8(multi),
          multiText: multi, missing: null,
          u8s: [0, 1, 127, 128, 255], i16s: [-32768, -1, 0, 1, 32767],
          u64s: [0n, 9007199254740993n, U64_MAX], emptyU64s: [], f64s: [-0, 1.5, -2.25],
          bools: [true, false, true], names: [utf8('alpha'), [], utf8('γ')],
          items: [{ id: 1, name: utf8('one') }, { id: 2, name: null }, { id: 3, name: [] }],
          mixed: [255, 4294967295, 65535], nested: { m: [1, 2, 3], tag: -1, arr: [10, 20, 30] },
          wide: [U64_MAX, -128], points: [[1, 2, 3], [-1.5, 0, 0.25]],
          padded: [[1, 2], [3, 4], [5, 6]], wides: [[1n, 1], [2n, -2]], missingVec: null,
          typedI16s: [-32768, -1, 0, 1, 32767], typedF64s: [-0, 1.5, -2.25],
        });
    },
  };
}

// MARK: Evolution/EnvelopeV1.fbs, EnvelopeV2.fbs: each version reads both

const envelopeV1Root: Root<EnvelopeV1> = {
  getRoot: (bb) => EnvelopeV1.getRootAsEnvelope(bb),
  getPrefixed: (bb) => EnvelopeV1.getSizePrefixedRootAsEnvelope(bb),
  hasIdentifier: (bb) => EnvelopeV1.bufferHasIdentifier(bb),
};
const envelopeV2Root: Root<EnvelopeV2> = {
  getRoot: (bb) => EnvelopeV2.getRootAsEnvelope(bb),
  getPrefixed: (bb) => EnvelopeV2.getSizePrefixedRootAsEnvelope(bb),
  hasIdentifier: (bb) => EnvelopeV2.bufferHasIdentifier(bb),
};

/** `[tag, seq, note]`; a tag the schema does not know gives `[tag]`. */
type MessageModel = [number, number, number[] | null] | [number] | null;

interface EnvelopeModel {
  level: number; message: MessageModel; messages: MessageModel[] | null; priority: number | null;
}

function readV2(e: EnvelopeV2): EnvelopeModel {
  const one = (tag: number, at: <T extends Ping | Pong>(obj: T) => T): MessageModel => {
    if (tag === Message.Ping) return [tag, at(new Ping()).seq(), null];
    if (tag === Message.Pong) {
      const pong = at(new Pong());
      return [tag, pong.seq(), bytes(pong.note(BYTES))];
    }
    return tag === Message.NONE ? null : [tag];
  };
  const has = e.bb!.__offset(e.bb_pos, 12) !== 0;
  assert.equal(e.messagesTypeLength(), e.messagesLength(), 'parallel vectors');
  return {
    level: e.level(), message: one(e.messageType(), (obj) => e.message(obj)),
    messages: list(has, e.messagesLength(), (i) => one(e.messagesType(i)!, (obj) => e.messages(i, obj))),
    priority: e.priority(),
  };
}

function readV1(e: EnvelopeV1): EnvelopeModel {
  const one = (tag: number, at: (obj: PingV1) => PingV1): MessageModel =>
    tag === 1 ? [tag, at(new PingV1()).seq(), null] : tag === 0 ? null : [tag];
  const has = e.bb!.__offset(e.bb_pos, 12) !== 0;
  return {
    level: e.level(), message: one(e.messageType(), (obj) => e.message(obj)),
    messages: list(has, e.messagesLength(), (i) => one(e.messagesType(i)!, (obj) => e.messages(i, obj))),
    priority: null,
  };
}

function checkEnvelope(label: string, data: Uint8Array, v1: EnvelopeModel, v2: EnvelopeModel): void {
  compare(`${label} read by V1`, data, (d) => readV1(open(d, envelopeV1Root, false)), v1);
  compare(`${label} read by V2`, data, (d) => readV2(open(d, envelopeV2Root, false)), v2);
}

const envelopeV1: MessageCase = {
  build() {
    const b = new flatbuffers.Builder(64);
    const one = PingV1.createPing(b, 1);
    const values = [PingV1.createPing(b, 2), PingV1.createPing(b, 3)];
    const types = EnvelopeV1.createMessagesTypeVector(b, [1, 1]);
    const messages = EnvelopeV1.createMessagesVector(b, values);
    EnvelopeV1.finishEnvelopeBuffer(b, EnvelopeV1.createEnvelope(b, 1, 1, one, types, messages));
    return b.asUint8Array();
  },
  check(data) {
    const want: EnvelopeModel = {
      level: 1, message: [1, 1, null], messages: [[1, 2, null], [1, 3, null]], priority: null,
    };
    checkEnvelope('envelope_v1', data, want, { ...want, priority: 5 });
  },
};

const envelopeV2: MessageCase = {
  build() {
    const b = new flatbuffers.Builder(64);
    const pong = (seq: number, note: string) => {
      const text = b.createString(note);
      return Pong.createPong(b, seq, text);
    };
    const one = pong(10, 'new');
    const values = [Ping.createPing(b, 11), pong(12, 'x'), Ping.createPing(b, 13)];
    const types = EnvelopeV2.createMessagesTypeVector(b, [Message.Ping, Message.Pong, Message.Ping]);
    const messages = EnvelopeV2.createMessagesVector(b, values);
    EnvelopeV2.finishEnvelopeBuffer(
      b, EnvelopeV2.createEnvelope(b, Level.Critical, Message.Pong, one, types, messages, 9));
    return b.asUint8Array();
  },
  check(data) {
    checkEnvelope('envelope_v2', data,
      // The old schema sees the new enum value and tags as plain numbers.
      { level: 2, message: [2], messages: [[1, 11, null], [2], [1, 13, null]], priority: null },
      { level: 2, message: [2, 10, utf8('new')],
        messages: [[1, 11, null], [2, 12, utf8('x')], [1, 13, null]], priority: 9 });
  },
};

// MARK: UnionVector.fbs

const sceneRoot: Root<Scene> = {
  getRoot: (bb) => Scene.getRootAsScene(bb),
  getPrefixed: (bb) => Scene.getSizePrefixedRootAsScene(bb),
  hasIdentifier: (bb) => Scene.bufferHasIdentifier(bb),
};

type ShapeModel = { x: number; y: number } | { text: number[] | null } | null;
interface SceneModel { id: number; shapes: ShapeModel[] | null; single: ShapeModel }

function sceneModel(s: Scene): SceneModel {
  const one = (tag: number, at: <T extends Point | Label>(obj: T) => T): ShapeModel => {
    if (tag === Shape.NONE) return null;
    if (tag === Shape.Point) {
      const p = at(new Point());
      return { x: p.x(), y: p.y() };
    }
    assert.equal(tag, Shape.Label, 'shape tag');
    return { text: bytes(at(new Label()).text(BYTES)) };
  };
  const has = (slot: number) => s.bb!.__offset(s.bb_pos, 4 + 2 * slot) !== 0;
  assert.equal(has(0), has(1), 'both vectors or none');
  assert.equal(s.shapesTypeLength(), s.shapesLength(), 'parallel vectors');
  return {
    id: s.id(),
    shapes: list(has(1), s.shapesLength(), (i) => one(s.shapesType(i)!, (obj) => s.shapes(i, obj))),
    single: one(s.singleType(), (obj) => s.single(obj)),
  };
}

function scene(want: SceneModel): MessageCase {
  return {
    build() {
      const b = new flatbuffers.Builder(64);
      const add = (shape: ShapeModel): [Shape, number] => {
        if (shape === null) return [Shape.NONE, 0];
        if ('x' in shape) return [Shape.Point, Point.createPoint(b, shape.x, shape.y)];
        const text = b.createString(new Uint8Array(shape.text!));
        return [Shape.Label, Label.createLabel(b, text)];
      };
      const shapes = want.shapes?.map(add);
      const types = shapes && Scene.createShapesTypeVector(b, shapes.map(([tag]) => tag));
      const values = shapes && Scene.createShapesVector(b, shapes.map(([, offset]) => offset));
      const [singleType, single] = add(want.single);
      Scene.startScene(b);
      if (types !== undefined && values !== undefined) {
        Scene.addShapesType(b, types);
        Scene.addShapes(b, values);
      }
      Scene.addSingleType(b, singleType);
      Scene.addSingle(b, single);
      Scene.addId(b, want.id);
      Scene.finishSceneBuffer(b, Scene.endScene(b));
      return b.asUint8Array();
    },
    check(data) {
      compare('union_vector', data, (d) => sceneModel(open(d, sceneRoot, false)), want);
    },
  };
}

export const fixtureCases: Record<string, MessageCase> = {
  sample: sample(false),
  sample_prefixed: sample(true),
  fields_values: fieldsValues,
  fields_empty: fieldsEmpty,
  item_v1: itemV1,
  item_v2: itemV2,
  collections: collections(false),
  collections_prefixed: collections(true),
  envelope_v1: envelopeV1,
  envelope_v2: envelopeV2,
  union_vector_empty: scene({ id: 1, shapes: [], single: null }),
  union_vector_mixed: scene({
    id: 2,
    shapes: [{ x: 1, y: -2 }, { text: utf8('alpha') }, { x: 2147483647, y: -2147483648 }, { text: [] }],
    single: { text: utf8('one') },
  }),
  union_vector_absent: scene({ id: 5, shapes: null, single: null }),
};
