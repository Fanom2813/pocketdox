// Dart only: the JavaScript half of the bridge between the scripts and Dart (host.dart is the other half).
// `dart tool/gen_jsvm.dart` puts this file into js.g.dart.
//
// Rules of the wire:
// - Values go in a binary format (see native/pd_js.c): the engine turns them into JavaScript values and the other
//   way round, with no text in between. What a script can not hold is made by a function of `decoders` or here.
// - A Dart object is a reference (__ref): an object with the prototype of its type, that has only a number.
//   A record comes with a snapshot of its plain values, an event with its properties.
// - Calls whose answer nobody needs (record.set, the query builder...) wait in the engine (__defer) and go with
//   the next call.
// - Properties are read all at once and are valid until something can have changed them (__tick).
'use strict';
const $pb = (() => {
  const host = __host, ref = __ref, refId = __refId, tick = __tick, scope = __scope, utf8 = __utf8, text = __text;
  const inWire = __wire, marker = __mark, defer_ = __defer, prepare = __prep, send = __send, flush_ = __flush;
  const selfFn = __selfFn, nativeRecord = __nativeRecord;
  const OP_CALL = 1, OP_TYPE = 2, OP_FLUSH = 3, OP_LOG = 4;
  const stringify = JSON.stringify, isArray = Array.isArray, defineProperty = Object.defineProperty;
  const RAW = Symbol('raw'), STATE = Symbol('state'), MODEL = Symbol('model');

  // ---- JavaScript -> binary is done by the engine (the toJSON methods know with inWire() that a value goes to
  // Dart). A script that wants JSON text gets it from encode().

  const NONE = 0, WIRE = 1, PLAIN = 2;
  let mode = NONE; // what the toJSON methods do
  let special = false; // with PLAIN: the last text has Dart objects

  function encode(v, m = PLAIN) {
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
    if (!inWire()) return undefined;
    if (this[RAW]) return marker('r', { i: refId(this[RAW]) });
    fns.set(++lastFn, { fn: this, scope: scope() });
    if (newFns) newFns.push(lastFn);
    return marker('f', { i: lastFn });
  });
  hidden(Error.prototype, 'toJSON', function () {
    if (!inWire()) return this;
    return marker('x', { m: errorText(this), s: cleanStack(this), v: this.value });
  });
  hidden(BigInt.prototype, 'toJSON', function () { return mode === NONE && !inWire() ? this : Number(this); });

  // ---- bytes: []byte of Go. It is a typed array, but has to look like an array of numbers.

  class Bytes extends Uint8Array {
    static get [Symbol.species]() { return Bytes; }
    map(f, t) { return Array.prototype.map.call(this, f, t); }
    concat(...v) { return Array.from(this).concat(...v.map((x) => x instanceof Uint8Array ? Array.from(x) : x)); }
    toJSON() { return inWire() ? this : Array.from(this); }
  }
  Array.isArray = (v) => isArray(v) || v instanceof Bytes;
  const bytesOf = (u) => new Bytes(u.buffer, u.byteOffset, u.length);

  // ---- binary -> JavaScript, in the engine. These make what it can not: the kinds of api.js (d, j, g, t).

  const decoders = {};

  // the records of a list are read together, see snapshot()
  // (weak, because a circle is only freed by the collector)
  const group = (v) => {
    const g = new WeakRef(v);
    for (const r of v) if (r instanceof types.Record.proto.constructor) state(r).group = g;
  };

  // ---- calls

  const dirty = new Map(); // changed lists and maps of properties -> [owner, name]
  let lastId = 0; // of objects that this side creates, always negative

  function flushDirty() {
    const all = [...dirty];
    dirty.clear();
    for (const [value, [owner, name]] of all) defer(owner, name === null ? 'setItems' : '=' + name, [value]);
  }

  function idOf(target, method) {
    if (target === null) return 0;
    const id = refId(target);
    if (id === undefined) throw new TypeError(`Value is not an object of the right type to call ${method}`);
    return id;
  }

  // Calls a method of target (null for the functions of the namespaces) and gives the answer.
  // `pure` calls change nothing, `keep` ones hold the functions in args for later.
  function call(target, method, args, pure, keep) {
    const id = idOf(target, method);
    const oldFns = newFns, mine = newFns = [];
    let r;
    try {
      if (dirty.size !== 0) flushDirty();
      prepare(id, method, args);
      newFns = oldFns;
      r = send(OP_CALL);
    } finally {
      newFns = oldFns;
      if (!keep) for (const f of mine) fns.delete(f);
      if (!pure) tick(1);
    }
    return r;
  }

  // methods that change no value of a record, so its snapshot stays
  const KEEPS_VALUES = new Set(['hide', 'unhide', 'withCustomData', 'ignoreEmailVisibility', 'ignoreUnchangedFields']);

  // A call with no answer. With an id its result is the object of that id.
  function defer(target, method, args, id = 0) {
    const t = idOf(target, method);
    const old = newFns;
    newFns = null;
    let size;
    try {
      size = defer_(t, method, args, id);
    } finally {
      newFns = old;
    }
    const s = target === null ? undefined : target[STATE];
    if (s !== undefined) {
      s.tick = -1;
      if (!KEEPS_VALUES.has(method)) s.snapTick = -1;
    }
    // (a script with a long loop of these should not fill the memory)
    if (size > 500000) flush();
  }

  function flush() {
    if (dirty.size !== 0) flushDirty();
    flush_(OP_FLUSH);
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
      if (inWire()) return marker('r', { i: refId(this) });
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
          // (the usual case: the values came with the object, or an earlier read has fetched them)
          const s = this[STATE];
          let v;
          if (s !== undefined && s.props !== null && s.tick === tick() && k in s.props) v = s.props[k];
          else {
            if (refId(this) === undefined) return undefined; // the prototype itself
            v = props(this, k, alone);
          }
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
      hidden(p, k, flag === 'self' ? selfFn(k, KEEPS_VALUES.has(k), flush)
        : flag === 'make' ? function (...a) { return create(type, k, a, this); }
        : method ? function (...a) { return call(this, ...method(...a)); }
        : function (...a) { return call(this, k, a); });
    }
    if (info.string) hidden(p, 'hasString', true);
    if (patches[name]) Object.defineProperties(p, Object.getOwnPropertyDescriptors(patches[name]));
    if (name === 'Record') {
      // (the usual calls of a record are C functions, the ones of api.js run when they have to)
      const d = Object.getOwnPropertyDescriptors(patches.Record);
      nativeRecord(p, [d.get.value, d.set.value, d.getString.value, d.getBool.value, d.getInt.value, d.getFloat.value, d.id.get, d.id.set, flush]);
    }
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
    return {
      message: refId(e) !== undefined ? '' : errorText(e),
      stack: e instanceof Error ? cleanStack(e) : '',
      value: { t: id, v: value },
    };
  };

  globalThis.__throw = (e) => {
    if (e.t !== undefined && thrown.has(e.t)) throw thrown.get(e.t);
    throw new GoError(e.message, e.v === null ? undefined : e.v);
  };

  // ---- Dart calls a script: [function, is a handler, app, args...]

  // A handler whose last act is `return e.next()` (and that has no try, await or comment) needs no call of next()
  // in the middle of the script: it gives the engine a sign, and Dart calls next() when the script has ended.
  // That is the same, because nothing of the script runs after the call, and saves a round trip for each event.
  const TAIL = Symbol('tail');
  let tailEvent = null;
  const ARROW = /^\s*(?:\(\s*(\w+)\s*\)|(\w+))\s*=>\s*([\s\S]*)$/, FUNCTION = /^function\s*\w*\s*\(\s*(\w+)\s*\)\s*\{([\s\S]*)\}$/;
  const isTail = (fn) => {
    const src = Function.prototype.toString.call(fn);
    let name, body;
    const m = ARROW.exec(src);
    if (m !== null) {
      name = m[1] ?? m[2];
      const rest = m[3];
      if (rest[0] !== '{') return new RegExp('^' + name + '\\.next\\(\\s*\\)\\s*$').test(rest);
      body = rest.slice(1, rest.lastIndexOf('}'));
    } else {
      const f = FUNCTION.exec(src);
      if (f === null) return false;
      [, name, body] = f;
    }
    // (a comment, a string or other code that could hide or change what the last line does: no)
    if (/\/[/*]|\b(?:try|catch|finally|await|async|yield|eval|arguments)\b/.test(body)) return false;
    return body.split('.next(').length === 2 && new RegExp('(?:^|[;{}\\s)])return\\s+' + name + '\\.next\\(\\s*\\)\\s*;?\\s*$').test(body);
  };
  const batched = new WeakSet();
  patches.Event = {
    next() {
      if (tailEvent === this) { tailEvent = null; return TAIL; }
      // (another script ran while the handler of __batch waited)
      if (batched.has(this)) return TAIL;
      return call(this, 'next', []);
    },
  };

  globalThis.__invoke = (a) => {
    const f = fns.get(a[0]);
    if (f === undefined) throw new Error('the function is gone');
    scope(a[2] === null ? f.scope : { app: a[2] });
    // (what a handler returns only counts when it is an error)
    const end = (v) => a[1] ? v === TAIL ? true : refId(v) === undefined && !(v instanceof Error) ? undefined : v : v;
    let r;
    try {
      if (a[1] && a.length === 4 && (f.tail ??= isTail(f.fn))) tailEvent = a[3];
      r = a.length === 4 ? f.fn(a[3]) : f.fn.apply(undefined, a.slice(3));
    } finally {
      tailEvent = null;
      flush();
    }
    if (r instanceof Promise) {
      return r.then((v) => { flush(); return end(v); }, (e) => { flush(); throw e; });
    }
    return end(r);
  };

  // Runs handlers that all end with `return e.next()` for a whole list: [functions, app, events]. One event after the
  // other is the same as one in the other then. The first one that does not call next() is the last.
  globalThis.__batch = ([ids, app, events]) => {
    const list = ids.map((id) => fns.get(id)), its = app === null ? null : { app };
    if (list.includes(undefined)) throw new Error('the function is gone');
    const end = (v) => refId(v) === undefined && !(v instanceof Error) ? undefined : v;
    try {
      for (const e of events) {
        batched.add(e);
        for (const f of list) {
          scope(its ?? f.scope);
          tailEvent = e;
          const r = f.fn(e);
          if (r === TAIL) continue;
          return r instanceof Promise ? r.then((v) => { flush(); return end(v); }, (x) => { flush(); throw x; }) : end(r);
        }
      }
      return true;
    } finally {
      tailEvent = null;
      flush();
    }
  };
  // Whether __batch can run a handler. (One that gives the event another app changes the ones after it.)
  const canBatch = (fn) => isTail(fn) && !/\bapp\b['"\]\s]*=[^=]/.test(Function.prototype.toString.call(fn));

  globalThis.__drop = (id) => { fns.delete(id); };

  globalThis.__reportUnhandled = () => {
    for (const e of __unhandled()) {
      host(OP_LOG, ['unhandled', `Unhandled promise rejection: ${errorText(e)}\n${e instanceof Error ? cleanStack(e) : ''}`.trim()]);
    }
  };

  __bind({
    bytesOf, proto, wrap, group, decoders, state: STATE,
    fn: (id) => hostFunction(wrap(id, 'Func')),
  });

  return {
    RAW, MODEL, WIRE, PLAIN, OP_LOG, Bytes, HostObject, GoError, patches, decoders, bytesOf,
    call, defer, create, flush, encode, proto, props, state, marker, hidden, tick, scope, utf8, text,
    stringify, isArray, host, refId, canBatch,
    mode: () => inWire() ? WIRE : mode,
    isSpecial: () => special,
    wire: inWire,
  };
})();
