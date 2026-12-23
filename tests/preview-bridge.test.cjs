const test = require('node:test');
const assert = require('node:assert/strict');
const {origin, create} = require('../preview-bridge.js');
const admin = 'https://admin.example.com';
const preview = 'https://preview.example.com';
const frame = {}, parent = {};
const bridge = create({adminOrigin:admin, previewOrigin:preview});

test('only explicit distinct secure origins enable the bridge', () => {
  assert.equal(origin('https://example.com/path'), null);
  assert.equal(origin('https://example.com@evil.example'), null);
  assert.equal(origin('*'), null);
  assert.equal(create({adminOrigin:admin, previewOrigin:admin}).configured, false);
  assert.equal(create({adminOrigin:admin, previewOrigin:''}).configured, false);
  assert.equal(bridge.isAdmin(admin), true);
  assert.equal(bridge.isPreview(preview), true);
});
test('reject unknown origins, windows and unexpected local origins', () => {
  assert.equal(bridge.fromPreview({origin:preview, source:frame}, frame, admin), true);
  assert.equal(bridge.fromPreview({origin:admin, source:frame}, frame, admin), false);
  assert.equal(bridge.fromPreview({origin:preview, source:{}}, frame, admin), false);
  assert.equal(bridge.fromPreview({origin:preview, source:frame}, frame, preview), false);
  assert.equal(bridge.fromAdmin({origin:admin, source:parent}, parent, preview), true);
  assert.equal(bridge.fromAdmin({origin:'null', source:parent}, parent, preview), false);
  assert.equal(bridge.fromAdmin({origin:admin, source:{}}, parent, preview), false);
});
test('activity only sends trusted events to the configured parent origin', () => {
  const handlers = {}, sent = [];
  const win = {location:{origin:preview}, parent:{postMessage:(...args)=>sent.push(args)},
    document:{addEventListener:(name, fn)=>{handlers[name]=fn;}}};
  bridge.bindPreviewActivity(win);
  handlers.pointerdown({isTrusted:false});
  handlers.pointerdown({isTrusted:true});
  handlers.keydown({isTrusted:true});
  assert.deepEqual(sent, [[{type:'tco:activity'}, admin]]);
});
