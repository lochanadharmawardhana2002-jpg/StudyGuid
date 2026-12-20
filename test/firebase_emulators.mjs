import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

// Fail closed. These requests must only run against local Firebase emulators.
const project = 'demo-studygrid';
assert.equal(process.env.GCLOUD_PROJECT, project);
function host(name) {
  const address = process.env[name];
  assert.match(address, /^(127\.0\.0\.1|localhost):\d+$/);
  return 'http://' + address;
}
const auth = host('FIREBASE_AUTH_EMULATOR_HOST') + '/identitytoolkit.googleapis.com/v1/accounts:';
const db = host('FIRESTORE_EMULATOR_HOST') + '/v1/projects/' + project + '/databases/(default)/documents/';
const storage = host('FIREBASE_STORAGE_EMULATOR_HOST') + '/v0/b/' + project + '.appspot.com/o';
async function request(url, token, body, method = body ? 'POST' : 'GET', denied = false) {
  const response = await fetch(url, {
    method, headers: {
      'Content-Type': typeof body === 'string' ? 'text/plain' : 'application/json',
      ...(token ? {Authorization: 'Bearer ' + token} : {}),
    }, body: typeof body === 'string' ? body : JSON.stringify(body),
  });
  const text = await response.text();
  if (denied) {
    assert.ok([401,403].includes(response.status), 'Expected access denied, got ' + response.status);
    return;
  }
  assert.ok(response.ok, response.status + ' ' + text.slice(0, 300));
  return text.startsWith('{') ? JSON.parse(text) : text;
}
const account = () => ({email: randomUUID() + '@example.test', password: randomUUID(), returnSecureToken: true});
const credentials = account();
const signup = await request(auth + 'signUp?key=demo', null, credentials);
const user = await request(auth + 'signInWithPassword?key=demo', null, credentials);
assert.equal(user.localId, signup.localId);
const other = (await request(auth + 'signUp?key=demo', null, account())).idToken;
const token = user.idToken;
console.log('PASS registration and password sign-in');
const root = 'users/' + user.localId;
const backup = root + '/backups/test';
const record = backup + '/records/courses_1';
const str = stringValue => ({stringValue});
const num = integerValue => ({integerValue: String(integerValue)});
const timestamp = {timestampValue: new Date().toISOString()};
const write = (path, fields, who = token, denied = false) =>
  request(db + path, who, {fields}, 'PATCH', denied);
const manifest = {status:str('uploading'), createdAt:timestamp, recordCount:num(1), documentCount:num(1), mediaCount:num(0)};
await write(backup, manifest);
const course = {kind:str('courses'),recordId:str('1'),data:{mapValue:{fields:{id:str('1'),title:str('Biology')}}}};
await write(record, course);
await write(backup + '/records/bad', {...course,extra:str('no')}, token, true);
await write(backup, {...manifest,status:str('complete'),completedAt:timestamp});
await write(root, {lastBackupAt:timestamp});
assert.equal((await request(db + record,token)).fields.data.mapValue.fields.title.stringValue,'Biology');
assert.equal((await request(db + root + '/backups',token)).documents.length,1);
await write(record,course,token,true);
await write(backup + '/records/new',course,token,true);
for (const who of [null,other]) {
  for (const path of [root,root+'/backups',backup,record,backup+'/chunks']) {
    await request(db+path,who,undefined,'GET',true);
  }
  await write(root,{lastBackupAt:timestamp},who,true);
  await write(root+'/backups/other',manifest,who,true);
}
console.log('PASS backup, readback, immutable records, denied anonymous and cross-account access');
const file = encodeURIComponent(root + '/files/test/materials/1/file.txt');
const upload = storage + '?uploadType=media&name=' + file;
const download = storage + '/' + file + '?alt=media';
await request(upload,token,'sample');
assert.equal(await request(download, token),'sample');
for (const who of [null,other]) {
  await request(download,who,undefined,'GET',true);
  await request(upload+'2',who,'sample','POST',true);
}
console.log('PASS private attachment upload and download');
