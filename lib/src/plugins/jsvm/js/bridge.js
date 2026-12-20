// Dart only: the JavaScript half of the bridge between the scripts and Dart (host.dart is the other half).
// `dart tool/gen_jsvm.dart` puts this file into js.g.dart.
//
// Rules of the wire:
// - Values go as JSON. What JSON can not hold is an object with the key KEY, a random text that a request can
//   not know, so data of a request is never taken for a reference.
// - A Dart object is a reference (__ref): an object with the prototype of its type, that has only a number.
// - Calls whose answer nobody needs (record.set, the query builder...) wait in `ops` and go with the next call.
// - Properties are read all at once and are valid until something can have changed them (__tick).
'use strict';
const $pb = (() => {
  const host = __host, ref = __ref, refId = __refId, tick = __tick, scope = __scope, utf8 = __utf8, text = __text;
  const JSON_ARG = 65536, OP_CALL = 1, OP_TYPE = 2, OP_FLUSH = 3, OP_LOG = 4;
  const KEY = host(0);
  const stringify = JSON.stringify, isArray = Array.isArray, defineProperty = Object.defineProperty;
  const RAW = Symbol('raw'), STATE = Symbol('state'), MODEL = Symbol('model');

  // ---- JavaScript -> JSON

  const NONE = 0, WIRE = 1, PLAIN = 2;
  let mode = NONE; // what the toJSON methods do
  let special = false; // the last text needs a decoder, or with PLAIN: the value has Dart objects
  let parts = [], partsLength = 0; // the bytes that go with the text

  const marker = (kind, v) => { special = true; v[KEY] = kind; return v; };

  function encode(v, m = WIRE) {
    const old = mode;
    mode = m;
    special = false;
    try {
      const s = stringify(v);
      return s === undefined ? 'null' : s;
    } finally {
      mode = old;
    }
  }

  const hidden = (o, name, value) => defineProperty(o, name, { value, writable: true, configurable: true });

  const fns = new Map();
  let lastFn = 0, newFns = null;

  hidden(Function.prototype, 'toJSON', function () {
    if (mode !== WIRE) return undefined;
    if (this[RAW]) return marker('r', { i: refId(this[RAW]) });
    fns.set(++lastFn, { fn: this, scope: scope() });
    if (newFns) newFns.push(lastFn);
    return marker('f', { i: lastFn });
  });
  hidden(Error.prototype, 'toJSON', function () {
    if (mode !== WIRE) return this;
    return marker('x', { m: errorText(this), s: cleanStack(this), v: this.value });
  });
  hidden(BigInt.prototype, 'toJSON', function () { return mode === NONE ? this : Number(this); });
  hidden(Uint8Array.prototype, 'toJSON', function () {
    if (mode !== WIRE) return this;
    parts.push(this);
    partsLength += this.length;
    return marker('b', { o: partsLength - this.length, n: this.length });
  });

  function takeBytes() {
    if (parts.length === 0) return undefined;
    let out = parts[0];
    if (parts.length > 1) {
      out = new Uint8Array(partsLength);
      let at = 0;
      for (const p of parts) { out.set(p, at); at += p.length; }
    }
    parts = [];
    partsLength = 0;
    return out;
  }

  // ---- bytes: []byte of Go. It is a typed array, but has to look like an array of numbers.

  class Bytes extends Uint8Array {
    static get [Symbol.species]() { return Bytes; }
    map(f, t) { return Array.prototype.map.call(this, f, t); }
    concat(...v) { return Array.from(this).concat(...v.map((x) => x instanceof Uint8Array ? Array.from(x) : x)); }
    toJSON() { return mode === WIRE ? super.toJSON() : Array.from(this); }
  }
  Array.isArray = (v) => isArray(v) || v instanceof Bytes;
  const bytesOf = (u) => new Bytes(u.buffer, u.byteOffset, u.length);

  // ---- JSON -> JavaScript

  const decoders = {
    r: (v) => {
      const o = wrap(v.i, v.t);
      if (v.s !== undefined) { const s = state(o); s.snap = v.s; s.snapTick = tick(); }
      if (v.p !== undefined) { const s = state(o); s.props = decode(v.p); s.tick = tick(); }
      return o;
    },
    f: (v) => hostFunction(wrap(v.i, 'Func')),
    n: (v) => Number(v.v),
    b: (v) => Bytes.from(atob(v.v), (c) => c.charCodeAt(0)),
  };

  function decode(v) {
    if (v === null || typeof v !== 'object') return v;
    if (isArray(v)) {
      let records = 0;
      for (let i = 0; i < v.length; i++) {
        const x = v[i];
        if (x !== null && typeof x === 'object') {
          v[i] = decode(x);
          if (x.t === 'Record' && v[i] !== x) records++;
        }
      }
      // the records of a list are read together, see snapshot()
      // (weak, because a circle is only freed by the collector)
      if (records > 1) {
        const group = new WeakRef(v);
        for (const r of v) if (r instanceof types.Record.proto.constructor) state(r).group = group;
      }
      return v;
    }
    const kind = v[KEY];
    if (kind !== undefined) return decoders[kind](v);
    for (const k in v) {
      const x = v[k];
      if (x !== null && typeof x === 'object') v[k] = decode(x);
    }
    return v;
  }

  const answer = (r) => {
    if (r === null || typeof r !== 'object') return r;
    if (r instanceof Uint8Array) return bytesOf(r);
    return isArray(r) && r[0] === KEY ? decode(r[1]) : r;
  };

  // ---- calls

  let ops = ''; // the calls that wait
  const dirty = new Map(); // changed lists and maps of properties -> [owner, name]
  let lastId = 0; // of objects that this side creates, always negative

  function pending() {
    if (dirty.size !== 0) {
      const all = [...dirty];
      dirty.clear();
      for (const [value, [owner, name]] of all) defer(owner, name === null ? 'setItems' : '=' + name, [value]);
    }
    const o = ops;
    ops = '';
    return o;
  }

  function idOf(target, method) {
    if (target === null) return 0;
    const id = refId(target);
    if (id === undefined) throw new TypeError(`Value is not an object of the right type to call ${method}`);
    return id;
  }

  // Calls a method of target (null for the functions of the namespaces) and gives the answer.
  // `pure` calls change nothing, `keep` ones hold the functions in args for later.
  function call(target, method, args, pure, keep, raw) {
    const id = idOf(target, method);
    const oldFns = newFns, mine = newFns = [];
    let r;
    try {
      const before = pending();
      const a = encode(args);
      const bytes = takeBytes();
      newFns = oldFns;
      r = host(JSON_ARG | OP_CALL, `[${id},${stringify(method)},${a},[${before}]]`, bytes);
    } finally {
      newFns = oldFns;
      if (!keep) for (const f of mine) fns.delete(f);
      if (!pure) tick(1);
    }
    return raw ? (isArray(r) && r[0] === KEY ? r[1] : r) : answer(r);
  }

  // methods that change no value of a record, so its snapshot stays
  const KEEPS_VALUES = new Set(['hide', 'unhide', 'withCustomData', 'ignoreEmailVisibility', 'ignoreUnchangedFields']);

  // A call with no answer. With an id its result is the object of that id.
  function defer(target, method, args, id = 0) {
    const t = idOf(target, method);
    const old = newFns;
    newFns = null;
    try {
      ops += `${ops && ','}[${t},${stringify(method)},${encode(args)},${id}]`;
    } finally {
      newFns = old;
    }
    const s = target === null ? undefined : target[STATE];
    if (s !== undefined) {
      s.tick = -1;
      if (!KEEPS_VALUES.has(method)) s.snapTick = -1;
    }
    // (a script with a long loop of these should not fill the memory)
    if (ops.length > 500000) flush();
  }

  function flush() {
    const o = pending();
    if (o) host(JSON_ARG | OP_FLUSH, `[${o}]`, takeBytes());
  }

  // A new object of a type whose constructor runs with the next call.
  function create(type, method, args, target = null) {
    const id = --lastId;
    const o = ref(id, proto(type));
    defer(target, method, args, id);
    return o;
  }

  // ---- references and their types

  class HostObject {
    toJSON() {
      if (mode === WIRE) return marker('r', { i: refId(this) });
      if (mode === PLAIN) { special = true; return null; }
      return call(this, 'toJSON', [], true);
    }
    toString() { return call(this, 'toString', [], true); }
    string() { return call(this, 'toString', [], true); }
  }

  const types = Object.create(null);
  const patches = Object.create(null); // methods that are written in JavaScript (see api.js)

  const state = (o) => o[STATE] ?? (hidden(o, STATE, { tick: -1, props: null, snap: null, snapTick: -1, group: null }), o[STATE]);

  function props(o, name, alone) {
    const s = state(o), now = tick();
    if (s.tick !== now || s.props === null) { s.props = {}; s.tick = now; }
    if (!(name in s.props)) {
      const v = call(o, alone ? '.' + name : '.', [], true);
      if (alone) s.props[name] = v; else Object.assign(s.props, v);
    }
    return s.props[name];
  }

  function proto(name) {
    const t = types[name];
    if (t) return t.proto;
    const info = host(OP_TYPE, name);
    const parent = info.parent ? proto(info.parent) : HostObject.prototype;
    // (a class, so that objects have the name of their type)
    const C = { [name]: class { constructor() { throw new TypeError('Illegal constructor'); } } }[name];
    const p = C.prototype;
    Object.setPrototypeOf(p, parent);
    types[name] = { proto: p };
    for (const n of info.props) {
      const alone = n[0] === '~', k = alone ? n.slice(1) : n;
      defineProperty(p, k, {
        configurable: true,
        enumerable: true,
        get() {
          if (refId(this) === undefined) return undefined; // the prototype itself
          const v = props(this, k, alone);
          return isTrackable(v) ? tracked(v, v, this, k) : v;
        },
        set(v) {
          call(this, '=' + k, [v], false, true);
        },
      });
    }
    for (const [k, flag, type] of info.methods) {
      const method = {
        pure: (...a) => [k, a, true],
        keep: (...a) => [k, a, false, true],
      }[flag];
      hidden(p, k, flag === 'self' ? function (...a) { defer(this, k, a); return this; }
        : flag === 'make' ? function (...a) { return create(type, k, a, this); }
        : method ? function (...a) { return call(this, ...method(...a)); }
        : function (...a) { return call(this, k, a); });
    }
    if (info.string) hidden(p, 'hasString', true);
    if (patches[name]) Object.defineProperties(p, Object.getOwnPropertyDescriptors(patches[name]));
    return p;
  }

  function wrap(id, type) {
    const o = ref(id, proto(type));
    return type === 'FieldsList' ? list(o) : type === 'RequestHeader' || type === 'ResponseHeader' ? headers(o) : o;
  }

  // http.Header: a map with methods.
  const headers = (o) => new Proxy({}, {
    get(t, k) {
      if (k === RAW) return o;
      if (typeof k !== 'string') return undefined;
      if (!(k in o)) return call(o, 'toMap', [], true)[k];
      return typeof o[k] === 'function' ? o[k].bind(o) : o[k];
    },
    set(t, k, v) { call(o, 'set', [k, String(isArray(v) ? v[0] : v)]); return true; },
    has(t, k) { return k in o || k in call(o, 'toMap', [], true); },
    ownKeys() { return Object.keys(call(o, 'toMap', [], true)); },
    getOwnPropertyDescriptor(t, k) {
      const value = call(o, 'toMap', [], true)[k];
      return value === undefined ? undefined : { value, enumerable: true, configurable: true, writable: true };
    },
  });

  function hostFunction(o) {
    const f = (...a) => call(o, 'call', a);
    hidden(f, RAW, o);
    return f;
  }

  // ---- lists and maps that Dart has to see the changes of

  const isTrackable = (v) => {
    if (v === null || typeof v !== 'object') return false;
    const p = Object.getPrototypeOf(v);
    return p === Object.prototype || p === Array.prototype;
  };

  const tracked = (v, root, owner, name) => new Proxy(v, {
    get(t, k) {
      const x = t[k];
      return isTrackable(x) && Object.hasOwn(t, k) ? tracked(x, root, owner, name) : x;
    },
    set(t, k, x) { t[k] = x; dirty.set(root, [owner, name]); return true; },
    deleteProperty(t, k) { delete t[k]; dirty.set(root, [owner, name]); return true; },
    defineProperty(t, k, d) { dirty.set(root, [owner, name]); return Reflect.defineProperty(t, k, d); },
  });

  // FieldsList: an array with the methods of the Dart object o.
  function list(o) {
    const items = Object.setPrototypeOf([], Object.create(Array.prototype));
    const methods = proto('FieldsList');
    let seen = -1;
    const fresh = () => {
      if (seen === tick() || dirty.has(items)) return;
      const now = call(o, 'items', [], true);
      items.length = 0;
      for (const x of now) Array.prototype.push.call(items, x);
      seen = tick();
    };
    return new Proxy(items, {
      get(t, k, self) {
        if (k === RAW) return o;
        if (typeof k === 'string' && (k in methods) && k !== 'toString' && k !== 'constructor') {
          const m = methods[k];
          return (...a) => { const r = m.apply(o, a); return r === o ? self : r; };
        }
        fresh();
        return t[k];
      },
      has(t, k) { fresh(); return k in t || k in methods; },
      ownKeys(t) { fresh(); return Reflect.ownKeys(t); },
      getOwnPropertyDescriptor(t, k) { fresh(); return Reflect.getOwnPropertyDescriptor(t, k); },
      set(t, k, v) { fresh(); t[k] = v; dirty.set(items, [o, null]); return true; },
      deleteProperty(t, k) { fresh(); delete t[k]; dirty.set(items, [o, null]); return true; },
      defineProperty(t, k, d) { fresh(); dirty.set(items, [o, null]); return Reflect.defineProperty(t, k, d); },
    });
  }

  // ---- errors

  // An error of Dart. `value` is the original one, eg. an ApiError.
  class GoError extends Error {
    constructor(message, value) {
      super(message);
      hidden(this, 'name', 'GoError');
      if (value !== undefined) this.value = value;
    }
  }

  const thrown = new Map(); // the last values that scripts threw, to throw the same one again
  let lastThrown = 0;

  const cleanStack = (e) => typeof e.stack === 'string'
    ? e.stack.split('\n').filter((l) => l && !l.includes('(<pb') && !l.includes('(native)') && !l.includes('at <pb')).join('\n')
    : '';
  const errorText = (e) => {
    try {
      return e instanceof GoError ? e.message : String(e);
    } catch {
      return 'script error';
    }
  };

  globalThis.__error = (e) => {
    const id = ++lastThrown;
    thrown.set(id, e);
    if (thrown.size > 200) thrown.delete(thrown.keys().next().value);
    const value = e instanceof GoError ? e.value : refId(e) !== undefined ? e : undefined;
    return encode({
      message: refId(e) !== undefined ? '' : errorText(e),
      stack: e instanceof Error ? cleanStack(e) : '',
      value: { t: id, v: value },
    });
  };

  globalThis.__throw = (e) => {
    if (e.t !== undefined && thrown.has(e.t)) throw thrown.get(e.t);
    throw new GoError(e.message, e.v === undefined ? undefined : decode(e.v));
  };

  // ---- Dart calls a script: [function, is a handler, app, args...]

  const result = (r) => {
    if (r === undefined) return undefined;
    const t = encode(r);
    // (bytes as a result go with the text, there is no second channel)
    if (parts.length !== 0) { takeBytes(); return encode(r instanceof Uint8Array ? Array.from(r) : null); }
    return special ? '!' + t : t;
  };

  globalThis.__invoke = (a) => {
    a = answer(a);
    const f = fns.get(a[0]);
    if (f === undefined) throw new Error('the function is gone');
    scope(a[2] === null ? f.scope : { app: a[2] });
    // (what a handler returns only counts when it is an error)
    const end = (v) => a[1] && refId(v) === undefined && !(v instanceof Error) ? undefined : result(v);
    let r;
    try {
      r = f.fn.apply(undefined, a.slice(3));
    } finally {
      flush();
    }
    if (r instanceof Promise) {
      return r.then((v) => { flush(); return end(v); }, (e) => { flush(); throw e; });
    }
    return end(r);
  };

  globalThis.__drop = (id) => { fns.delete(id); };

  globalThis.__reportUnhandled = () => {
    for (const e of __unhandled()) {
      host(OP_LOG, ['unhandled', `Unhandled promise rejection: ${errorText(e)}\n${e instanceof Error ? cleanStack(e) : ''}`.trim()]);
    }
  };

  return {
    KEY, RAW, MODEL, WIRE, PLAIN, OP_LOG, Bytes, HostObject, GoError, patches, decoders, bytesOf,
    call, defer, create, flush, encode, decode, answer, proto, props, state, marker, hidden, tick, scope, utf8, text,
    stringify, isArray, host, refId,
    mode: () => mode,
    isSpecial: () => special,
    wire: () => mode === WIRE,
  };
})();
