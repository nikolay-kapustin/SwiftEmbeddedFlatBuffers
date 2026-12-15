// The official implementation as a command, for the exchange of files with
// FixtureTool (Scripts/test-interop.sh).
//   node dist/src/reference.js encode MESSAGE OUT.bin
//   node dist/src/reference.js check MESSAGE IN.bin swift|official
import { readFileSync, writeFileSync } from 'node:fs';
import { build, check, messages, type Message } from './telemetry.js';

const [command, name, path, writer] = process.argv.slice(2);
if (!messages.includes(name as Message)) throw new Error(`unknown message ${name}`);
const message = name as Message;
if (command === 'encode') {
  writeFileSync(path, build(message));
} else if (command === 'check' && (writer === 'swift' || writer === 'official')) {
  check(message, readFileSync(path), writer);
  console.log(`js ${message}: every value of the ${writer} binary matches`);
} else {
  throw new Error('usage: reference.js encode MESSAGE FILE | check MESSAGE FILE swift|official');
}
