// The official implementation as a command, for the exchange of files with
// FixtureTool (Scripts/test-interop.sh).
//   node dist/src/reference.js encode MESSAGE OUT.bin
//   node dist/src/reference.js check MESSAGE IN.bin swift|official
//   node dist/src/reference.js list
import { readFileSync, writeFileSync } from 'node:fs';
import { cases } from './cases.js';

const [command, name, path, writer] = process.argv.slice(2);
if (command === 'list') {
  console.log(Object.keys(cases).join('\n'));
} else {
  const message = cases[name];
  if (message === undefined) throw new Error(`unknown message ${name}`);
  if (command === 'encode') {
    writeFileSync(path, message.build());
  } else if (command === 'check' && (writer === 'swift' || writer === 'official')) {
    message.check(readFileSync(path), writer);
    console.log(`js ${name}: every value of the ${writer} binary matches`);
  } else {
    throw new Error('usage: reference.js encode MESSAGE FILE | check MESSAGE FILE swift|official | list');
  }
}
