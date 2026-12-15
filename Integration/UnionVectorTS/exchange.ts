// Union vector exchange, TypeScript side: generated accessors + the official
// `flatbuffers` package. Reads a Scene into the canonical model, or writes
// one of the shared cases with the generated builder API.
//   node out/exchange.js read FILE.bin      -> canonical JSON on stdout
//   node out/exchange.js write CASE FILE.bin
import * as flatbuffers from 'flatbuffers';
import { readFileSync, writeFileSync } from 'node:fs';
import { Scene } from './ts/uv/scene.js';
import { Point } from './ts/uv/point.js';
import { Label } from './ts/uv/label.js';
import { Shape } from './ts/uv/shape.js';

type Item = { type: 'NONE' } | { type: 'Point', x: number, y: number } | { type: 'Label', text: string };

function item(type: Shape, obj: Point | Label | null): Item {
  if (type === Shape.Point) { const p = obj as Point; return { type: 'Point', x: p.x(), y: p.y() }; }
  if (type === Shape.Label) { const l = obj as Label; return { type: 'Label', text: l.text() ?? '' }; }
  return { type: 'NONE' };
}

function read(path: string): object {
  const bb = new flatbuffers.ByteBuffer(new Uint8Array(readFileSync(path)));
  if (!Scene.bufferHasIdentifier(bb)) throw new Error('identifier');
  const s = Scene.getRootAsScene(bb);
  const typesLength = s.shapesTypeLength(), valuesLength = s.shapesLength();
  const shapes: Item[] = [];
  // The generated API has no pair check: it trusts shapesTypeLength.
  for (let i = 0; i < Math.min(typesLength, valuesLength); i++) {
    const t = s.shapesType(i) ?? Shape.NONE;
    shapes.push(item(t, t === Shape.NONE ? null : s.shapes(i, t === Shape.Point ? new Point() : new Label())));
  }
  const st = s.singleType();
  const single = st === Shape.NONE ? null : item(st, s.single(st === Shape.Point ? new Point() : new Label()));
  return { id: s.id(), typesLength, valuesLength, shapes, single };
}

function write(name: string, path: string): void {
  const b = new flatbuffers.Builder(64);
  let types = 0, values = 0, singleType = Shape.NONE, single = 0;
  const label = (text: string) => { const t = b.createString(text); return Label.createLabel(b, t); };
  if (name === 'empty') {
    types = Scene.createShapesTypeVector(b, []);
    values = Scene.createShapesVector(b, []);
  } else if (name === 'mixed') {
    const o = [Point.createPoint(b, 1, -2), label('alpha'), Point.createPoint(b, 2147483647, -2147483648), label('')];
    types = Scene.createShapesTypeVector(b, [Shape.Point, Shape.Label, Shape.Point, Shape.Label]);
    values = Scene.createShapesVector(b, o);
    singleType = Shape.Label; single = label('one');
  } else if (name === 'none_middle') {
    // NONE in the middle: the generated createShapesVector only takes
    // offsets, and Builder.addOffset(0) writes a non-zero word. The zero
    // word is written by hand with the low-level vector API.
    const p = Point.createPoint(b, 5, 6), l = label('beta');
    types = Scene.createShapesTypeVector(b, [Shape.Point, Shape.NONE, Shape.Label]);
    Scene.startShapesVector(b, 3);
    b.addOffset(l); b.addInt32(0); b.addOffset(p);
    values = b.endVector();
  } else if (name === 'none_fake') {
    // What the generated API does with 0 as "no offset" (for the report).
    const p = Point.createPoint(b, 5, 6), l = label('beta');
    types = Scene.createShapesTypeVector(b, [Shape.Point, Shape.NONE, Shape.Label]);
    values = Scene.createShapesVector(b, [p, 0, l]);
  } else if (name !== 'absent') {
    throw new Error('unknown case ' + name);
  }
  Scene.startScene(b);
  if (name !== 'absent') { Scene.addShapesType(b, types); Scene.addShapes(b, values); }
  if (single !== 0) { Scene.addSingleType(b, singleType); Scene.addSingle(b, single); }
  Scene.addId(b, ({ empty: 1, mixed: 2, none_middle: 3, none_fake: 3, absent: 5 } as Record<string, number>)[name]);
  Scene.finishSceneBuffer(b, Scene.endScene(b));
  writeFileSync(path, b.asUint8Array());
}

const [cmd, a, c] = process.argv.slice(2);
if (cmd === 'read') console.log(JSON.stringify(read(a)));
else if (cmd === 'write') write(a, c);
else throw new Error('usage');
