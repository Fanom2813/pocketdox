// Ported from: plugins/jsvm/binds.go
// Ported from: plugins/jsvm/form_data.go
// Ported from: plugins/jsvm/mapper.go
//
// The globals of the scripts, on top of bridge.js. What needs Dart is in lib/src/plugins/jsvm/binds*.dart.
'use strict';
(() => {
  const {
    RAW, MODEL, WIRE, PLAIN, OP_LOG, Bytes, HostObject, GoError, patches, decoders, bytesOf, call, defer, create, flush,
    encode, proto, state, marker, hidden, tick, scope, utf8, text, stringify, host, refId, mode, isSpecial, wire, canBatch,
  } = $pb;
  const G = globalThis;
  const snapGet = __snapGet, snapDrop = __snapDrop, snapObject = __snapObject;
  const def = (name, value) => { G[name] = value; };
  const bytesOfText = (s) => bytesOf(utf8(String(s)));
  const pad = (n, w = 2) => String(n).padStart(w, '0');

  // ---------------------------------------------------------------- values of Go

  // types.JSONRaw: the bytes of a JSON text.
  class JSONRaw extends Bytes {
    static get [Symbol.species]() { return Bytes; }
    string() { return text(this); }
    toString() { return text(this); }
    marshalJSON() { return Array.from(this); }
    isZero() { return this.length === 0; }
    toJSON() {
      if (mode() === WIRE) return marker('j', { v: text(this) });
      return this.length === 0 ? null : JSON.parse(text(this));
    }
  }
  decoders.j = (v) => { const u = utf8(v.v); return new JSONRaw(u.buffer, u.byteOffset, u.length); };

  // types.JSONMap. Its keys are plain properties.
  class JSONMap {
    constructor(data) { Object.assign(this, data); }
    get(key) { return this[key] ?? null; }
    set(key, value) { this[key] = value; }
    string() { return stringify(this); }
    toString() { return stringify(this); }
  }
  for (const k of ['get', 'set', 'string', 'toString']) defineHidden(JSONMap.prototype, k);
  function defineHidden(o, k) { Object.defineProperty(o, k, { enumerable: false }); }

  class GeoPoint {
    constructor(p) { this.lon = Number(p?.lon ?? 0); this.lat = Number(p?.lat ?? 0); }
    asMap() { return { lon: this.lon, lat: this.lat }; }
    string() { return stringify(this.asMap()); }
    toString() { return this.string(); }
    toJSON() { return mode() === WIRE ? marker('g', this.asMap()) : this.asMap(); }
  }
  decoders.g = (v) => new GeoPoint(v);

  // time.Time, with milliseconds.
  const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
  const ZERO_TIME = -62135596800000;
  class Time {
    constructor(ms, zone = 'UTC') {
      hidden(this, 'ms', ms);
      hidden(this, 'zone', zone);
    }
    #date() {
      return new Date(this.ms + this.#offset() * 1000);
    }
    #offset() { return this.zone === 'UTC' ? 0 : call(null, 'time.offset', [this.ms, this.zone], true)[0]; }
    unix() { return Math.floor(this.ms / 1000); }
    unixMilli() { return this.ms; }
    unixMicro() { return this.ms * 1000; }
    unixNano() { return this.ms * 1000000; }
    nanosecond() { return (((this.ms % 1000) + 1000) % 1000) * 1000000; }
    year() { return this.#date().getUTCFullYear(); }
    month() { return this.#date().getUTCMonth() + 1; }
    day() { return this.#date().getUTCDate(); }
    hour() { return this.#date().getUTCHours(); }
    minute() { return this.#date().getUTCMinutes(); }
    second() { return this.#date().getUTCSeconds(); }
    weekday() { return this.#date().getUTCDay(); }
    yearDay() { const d = this.#date(); return Math.floor((d - Date.UTC(d.getUTCFullYear(), 0, 1)) / 86400000) + 1; }
    date() { return [this.year(), this.month(), this.day()]; }
    clock() { return [this.hour(), this.minute(), this.second()]; }
    add(nanoseconds) { return new Time(this.ms + Math.trunc(Number(nanoseconds) / 1000000), this.zone); }
    addDate(years, months, days) {
      const d = this.#date();
      d.setUTCFullYear(d.getUTCFullYear() + years, d.getUTCMonth() + months, d.getUTCDate() + days);
      return new Time(d.getTime() - this.#offset() * 1000, this.zone);
    }
    sub(other) { return (this.ms - msOf(other)) * 1000000; }
    after(other) { return this.ms > msOf(other); }
    before(other) { return this.ms < msOf(other); }
    equal(other) { return this.ms === msOf(other); }
    compare(other) { return Math.sign(this.ms - msOf(other)); }
    isZero() { return this.ms === ZERO_TIME; }
    utc() { return new Time(this.ms); }
    local() { return new Time(this.ms, 'Local'); }
    in(zone) { return new Time(this.ms, zone.string()); }
    location() { return new Timezone(this.zone); }
    truncate(d) { const n = Math.max(1, Math.trunc(d / 1000000)); return new Time(this.ms - (((this.ms - ZERO_TIME) % n) + n) % n, this.zone); }
    round(d) { return this.add(d / 2).truncate(d); }
    format(layout) { return call(null, 'time.format', [this.ms, this.zone, String(layout)], true); }
    string() { return this.format('2006-01-02 15:04:05.999999999 -0700 MST'); }
    toString() { return this.string(); }
    valueOf() { return this.ms; }
    toJSON() { return mode() === WIRE ? marker('t', { v: this.ms }) : this.format('2006-01-02T15:04:05.999999999Z07:00'); }
  }
  decoders.t = (v) => new Time(v.v);

  const msOf = (v) => v instanceof Time || v instanceof DateTime ? v.ms : v instanceof Date ? v.getTime() : Number(v);

  // types.DateTime
  class DateTime {
    constructor(value, zone) {
      let ms;
      if (typeof value === 'number') ms = value; // (from this file)
      else if (typeof value === 'string' && value !== '') {
        ms = /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}Z$/.test(value)
          ? Date.parse(value.replace(' ', 'T'))
          : call(null, 'time.parse', [value, typeof zone === 'string' ? zone : ''], true);
      } else ms = Date.now();
      hidden(this, 'ms', ms);
    }
    time() { return new Time(this.ms); }
    string() {
      if (this.isZero()) return '';
      const d = new Date(this.ms);
      const y = d.getUTCFullYear();
      return y < 0 || y > 9999 ? d.toISOString() : `${pad(y, 4)}${d.toISOString().slice(4).replace('T', ' ')}`;
    }
    toString() { return this.string(); }
    value() { return this.string(); }
    unix() { return Math.floor(this.ms / 1000); }
    unixMilli() { return this.ms; }
    isZero() { return this.ms === ZERO_TIME; }
    add(nanoseconds) { return new DateTime(this.ms + Math.trunc(Number(nanoseconds) / 1000000)); }
    addDate(years, months, days) { return new DateTime(this.time().addDate(years, months, days).ms); }
    sub(other) { return (this.ms - msOf(other)) * 1000000; }
    after(other) { return this.ms > msOf(other); }
    before(other) { return this.ms < msOf(other); }
    equal(other) { return this.ms === msOf(other); }
    compare(other) { return Math.sign(this.ms - msOf(other)); }
    valueOf() { return this.string(); }
    toJSON() { return mode() === WIRE ? marker('d', { v: this.string() }) : this.string(); }
  }
  decoders.d = (v) => v.v === '' ? new DateTime(ZERO_TIME) : new DateTime(v.v);
  def('DateTime', DateTime);

  // note: named Timezone to avoid conflicts with the JS Location interface.
  class Timezone {
    constructor(name) {
      hidden(this, 'name', name === 'Local' || name === 'UTC' ? name : call(null, 'time.zone', [typeof name === 'string' ? name : ''], true));
    }
    string() { return this.name; }
    toString() { return this.name; }
    toJSON() { return wire() ? this.name : {}; }
  }
  def('Timezone', Timezone);

  // context.Context
  const BASE_CONTEXT = 'context.Background';
  class Context {
    constructor(parent, key, value) {
      hidden(this, 'parent', parent instanceof Context ? parent : null);
      hidden(this, 'values', key === undefined || key === null ? null : [key, value]);
    }
    value(key) {
      for (let c = this; c; c = c.parent) if (c.values && c.values[0] === key) return c.values[1] ?? null;
      return null;
    }
    deadline() {
      for (let c = this; c; c = c.parent) if (c.until !== undefined) return [new Time(c.until), true];
      return [new Time(ZERO_TIME), false];
    }
    err() {
      for (let c = this; c; c = c.parent) {
        if (c.canceled) return new GoError('context canceled');
        if (c.until !== undefined && Date.now() >= c.until) return new GoError('context deadline exceeded');
      }
      return null;
    }
    done() { return null; }
    string() { return BASE_CONTEXT; }
    toJSON() { return {}; }
  }
  def('Context', Context);
  def('TimeoutContext', class TimeoutContext extends Context {
    constructor(seconds, parent) {
      if (!Number.isInteger(seconds)) {
        throw new Error('ContextWithTimeout first argument must be a valid duration number in seconds');
      }
      super(parent);
      const until = Date.now() + seconds * 1000;
      const before = this.parent?.deadline();
      hidden(this, 'until', before?.[1] ? Math.min(until, before[0].ms) : until);
    }
    cancel() { hidden(this, 'canceled', true); }
  });

  // ---------------------------------------------------------------- core

  const MAX_MEMORY = 32 << 20;
  const isReader = (v) => v instanceof HostObject && typeof v.__read === 'function';
  const read = (r, max) => r.__read(max > 0 ? max : MAX_MEMORY);

  def('readerToString', (reader, maxBytes) => text(isReader(reader) ? read(reader, maxBytes) : toBytes(reader)));

  def('toBytes', (raw, maxReaderBytes) => {
    if (raw === null || raw === undefined) return new Bytes(0);
    if (raw instanceof Bytes) return raw;
    if (raw instanceof Uint8Array) return bytesOf(raw);
    if (isReader(raw)) return read(raw, maxReaderBytes);
    if (Array.isArray(raw) && raw.every((x) => typeof x === 'number')) return Bytes.from(raw);
    return bytesOfText(toString(raw));
  });

  def('toString', (raw, maxReaderBytes) => {
    if (raw === null || raw === undefined) return '';
    if (typeof raw !== 'object') return String(raw);
    if (raw instanceof Uint8Array) return text(raw);
    if (isReader(raw)) return text(read(raw, maxReaderBytes));
    if (raw instanceof Error) return raw instanceof GoError ? raw.message : String(raw);
    if (raw instanceof HostObject && raw.hasString) return raw.string();
    if (raw instanceof DateTime || raw instanceof Time || raw instanceof Timezone || raw instanceof GeoPoint) return raw.string();
    return stringify(raw) ?? '';
  });

  def('sleep', (milliseconds) => { call(null, 'sleep', [Math.trunc(Number(milliseconds) || 0)]); });

  def('arrayOf', (model) => { const a = []; hidden(a, MODEL, model); return a; });

  def('unmarshal', (data, dst) => {
    const json = JSON.parse(stringify(data) ?? 'null');
    if (dst instanceof HostObject) { call(dst, 'load', [json]); return; }
    assign(dst, json);
  });

  // ---- DynamicModel

  class Null {
    constructor(kind) { hidden(this, 'kind', kind); }
    toJSON() { return null; }
    toString() { return 'null'; }
  }
  for (const kind of ['String', 'Float', 'Int', 'Bool', 'Array', 'Object']) def('null' + kind, () => new Null(kind.toLowerCase()));

  const parseJSON = (v) => {
    if (typeof v !== 'string') return v;
    try { return JSON.parse(v); } catch { return null; }
  };
  const casts = {
    string: (v) => v === null ? '' : typeof v === 'object' ? toString(v) : String(v),
    float: (v) => Number(v) || 0,
    int: (v) => Math.trunc(Number(v)) || 0,
    bool: (v) => v === true || v === 1 || v === '1' || v === 'true' || v === 't' || v === 'T' || v === 'TRUE' || v === 'True',
    array: (v) => { const a = parseJSON(v); return a === null || a === '' ? [] : Array.isArray(a) ? a : [a]; },
    object: (v) => { const o = parseJSON(v); return o === null || typeof o !== 'object' ? new JSONMap() : new JSONMap(o); },
    any: (v) => v,
  };

  const kindOf = (v) => {
    if (v instanceof Null) return [v.kind, true];
    switch (typeof v) {
      case 'string': return ['string', false];
      case 'boolean': return ['bool', false];
      case 'number': return [Number.isInteger(v) && !Object.is(v, -0) ? 'int' : 'float', false];
      case 'object': return v === null ? ['any', true] : [Array.isArray(v) ? 'array' : 'object', false];
    }
    return ['any', true];
  };

  class DynamicModel {
    constructor(shape) {
      if (shape === null || typeof shape !== 'object' || Object.keys(shape).length === 0) {
        throw new Error('[DynamicModel] missing shape data');
      }
      const kinds = {};
      for (const k of Object.keys(shape).sort()) {
        const kind = kinds[k] = kindOf(shape[k]);
        this[k] = kind[1] ? null : casts[kind[0]](kind[0] === 'array' || kind[0] === 'object' ? JSON.parse(stringify(shape[k])) : shape[k]);
      }
      hidden(this, MODEL, kinds);
    }
  }
  def('DynamicModel', DynamicModel);

  // Sets the values of the known keys (all keys without a model).
  function assign(dst, data) {
    if (data === null || typeof data !== 'object') return dst;
    const kinds = dst instanceof DynamicModel ? dst[MODEL] : null;
    for (const k of Object.keys(data)) {
      if (kinds === null) { dst[k] = data[k]; continue; }
      const kind = kinds[k];
      if (kind) dst[k] = data[k] === null && kind[1] ? null : casts[kind[0]](data[k]);
    }
    return dst;
  }
  const copyOf = (model) => {
    const o = Object.create(DynamicModel.prototype);
    hidden(o, MODEL, model[MODEL]);
    for (const k of Object.keys(model)) {
      o[k] = model[k] !== null && typeof model[k] === 'object' ? casts[model[MODEL][k][0]](JSON.parse(stringify(model[k]))) : model[k];
    }
    return o;
  };

  // ---- constructors of Dart objects

  // A global class whose instances are Dart objects of `type`, made by the function `new.<name>`.
  function constructor(name, type = name) {
    const C = { [name]: function (...args) {
      if (!new.target) throw new TypeError(`Class constructor ${name} cannot be invoked without 'new'`);
      return call(null, 'new.' + name, args, true, true);
    } }[name];
    Object.defineProperty(C, Symbol.hasInstance, { value: (v) => isA(v, name, type) });
    def(name, C);
  }
  const API_ERRORS = { NotFoundError: 404, BadRequestError: 400, ForbiddenError: 403, UnauthorizedError: 401, TooManyRequestsError: 429, InternalServerError: 500 };
  const isA = (v, name, type) => v !== null && typeof v === 'object' && refId(v[RAW] ?? v) !== undefined
    && Object.prototype.isPrototypeOf.call(proto(type), v[RAW] ?? v) && (API_ERRORS[name] === undefined || v.status === API_ERRORS[name]);

  // (a record is used by nearly every script, so it needs no call of its own)
  def('Record', function Record(collection, data) {
    if (!new.target) throw new TypeError("Class constructor Record cannot be invoked without 'new'");
    return create('Record', 'new.Record', data === undefined ? [collection] : [collection, data]);
  });
  Object.defineProperty(G.Record, Symbol.hasInstance, { value: (v) => isA(v, 'Record', 'Record') });

  constructor('Collection');
  constructor('FieldsList');
  for (const f of ['Field', 'NumberField', 'BoolField', 'TextField', 'URLField', 'EmailField', 'EditorField', 'PasswordField',
    'DateField', 'AutodateField', 'JSONField', 'RelationField', 'SelectField', 'FileField', 'GeoPointField']) constructor(f);
  for (const c of ['MailerMessage', 'Command', 'RequestInfo', 'Middleware', 'ValidationError', 'Cookie', 'SubscriptionMessage']) constructor(c);
  for (const c of ['AppleClientSecretCreateForm', 'RecordUpsertForm', 'TestEmailSendForm', 'TestS3FilesystemForm']) constructor(c);
  for (const c of ['ApiError', ...Object.keys(API_ERRORS)]) constructor(c, 'ApiError');

  // ---- records: the fields come all at once, and for the other records of a list too

  function snapshot(record) {
    const s = state(record), now = tick();
    if (s.snap !== null && s.snapTick === now) return s.snap;
    if (s.snapTick === now) {
      // (the values came with the record, and nobody has needed them all)
      const o = snapObject(record);
      if (o !== undefined) return s.snap = o;
    }
    const list = [record], ids = [refId(record)];
    const group = s.group?.deref();
    if (group !== undefined) {
      let i = group.indexOf(record);
      for (i++; i > 0 && i < group.length && list.length < 64; i++) {
        const r = group[i];
        const id = r === null || typeof r !== 'object' ? undefined : refId(r);
        if (id !== undefined && state(r).snapTick !== now) { list.push(r); ids.push(id); }
      }
    }
    // (the engine decoded the snapshots, they have plain values only)
    const snaps = call(null, 'records', [ids], true);
    const at = tick();
    for (let i = 0; i < list.length; i++) {
      const t = state(list[i]);
      t.snap = snaps[i];
      t.snapTick = at;
    }
    return s.snap;
  }
  // (a list is a copy for each reader, like everything that a script can change)
  const own = (v) => Array.isArray(v) && !(v instanceof Bytes) ? v.slice() : v;

  // The value of a field that came with the record, if it did and nothing has changed it (else undefined).
  const fromSnap = (r, key) => {
    const s = state(r);
    return s.snap === null && s.snapTick === tick() ? snapGet(r, key) : undefined;
  };

  patches.Record = {
    get(key) {
      const b = fromSnap(this, key);
      if (b !== undefined) return b;
      const s = snapshot(this);
      // (Go's nil is null in goja, also for a missing field)
      if (!Object.hasOwn(s, key)) return call(this, 'get', [key], true) ?? null;
      return own(s[key]);
    },
    set(key, value) {
      // A set changes only its own field (also with a modifier, like "tags+"): the snapshot keeps the other ones,
      // and a get of this field asks Dart, which normalizes the value.
      const s = state(this), now = tick(), blob = s.snap === null && s.snapTick === now;
      const keep = blob || s.snap !== null && s.snapTick === now;
      defer(this, 'set', [key, value]);
      if (!keep || key === 'expand') return;
      const k = typeof key === 'string' ? key : String(key), n = k.length;
      const mod = n !== 0 && (k.charCodeAt(0) === 43 || k.charCodeAt(n - 1) === 43 || k.charCodeAt(n - 1) === 45);
      const name = mod ? k.replace(/^\+|[+-]$/g, '') : k;
      if (blob) snapDrop(this, name); else delete s.snap[name];
      s.snapTick = now;
    },
    getString(key) {
      const v = fromSnap(this, key) ?? snapshot(this)[key];
      return typeof v === 'string' ? v : call(this, 'getString', [key], true);
    },
    getBool(key) {
      const v = fromSnap(this, key) ?? snapshot(this)[key];
      return typeof v === 'boolean' ? v : call(this, 'getBool', [key], true);
    },
    getInt(key) {
      const v = fromSnap(this, key) ?? snapshot(this)[key];
      return typeof v === 'number' ? Math.trunc(v) : call(this, 'getInt', [key], true);
    },
    getFloat(key) {
      const v = fromSnap(this, key) ?? snapshot(this)[key];
      return typeof v === 'number' ? v : call(this, 'getFloat', [key], true);
    },
    get id() {
      if (refId(this) === undefined) return undefined;
      const b = fromSnap(this, 'id');
      if (b !== undefined) return b;
      const s = snapshot(this);
      return Object.hasOwn(s, 'id') ? s.id : call(this, 'get', ['id'], true);
    },
    set id(v) { defer(this, 'set', ['id', v]); },
    unmarshalJSONField(key, dst) {
      const v = call(this, 'jsonField', [key], true);
      if (dst instanceof HostObject) call(dst, 'load', [v]); else if (Array.isArray(dst)) dst.splice(0, dst.length, ...(v ?? [])); else assign(dst, v);
    },
  };

  // ---- queries

  // Puts the rows of a query into a script object, like the struct scan of dbx.
  function scanAll(query, dst) {
    const model = dst?.[MODEL];
    if (model instanceof DynamicModel) {
      dst.length = 0;
      for (const row of call(query, 'rowsOf', [])) dst.push(assign(copyOf(model), row));
      return;
    }
    const found = model instanceof HostObject ? call(query, 'all', [model]) : call(query, 'rowsOf', []);
    dst.splice(0, dst.length, ...found);
  }
  function scanOne(query, dst) {
    if (dst instanceof HostObject) { call(query, 'one', [dst]); return; }
    assign(dst, call(query, 'oneOf', []));
  }
  function scanColumn(query, dst) {
    const kind = dst?.[MODEL] === undefined ? 'any' : kindOf(dst[MODEL])[0];
    const values = call(query, 'column', []);
    if (!Array.isArray(dst)) return values;
    dst.splice(0, dst.length, ...values.map((v) => v === null && dst[MODEL] instanceof Null ? null : casts[kind](v)));
  }
  const scans = {
    all(dst) { scanAll(this, dst); },
    one(dst) { scanOne(this, dst); },
    column(dst) { return scanColumn(this, dst); },
    row(...dst) {
      const values = call(this, 'row', []);
      dst.forEach((d, i) => { if (Array.isArray(d)) d.splice(0, d.length, values[i]); });
      return values;
    },
  };
  // The rows of a query, one after the other. (All of them are read at once.)
  class Rows {
    #columns; #rows; #at = -1;
    constructor([columns, rows]) { this.#columns = columns; this.#rows = rows; }
    #row() {
      const r = this.#rows[this.#at];
      if (r === undefined) throw new Error('sql: Scan called without calling Next');
      return r;
    }
    next() { return ++this.#at < this.#rows.length; }
    nextResultSet() { return false; }
    err() { return null; }
    close() { this.#rows = []; }
    columns() { return [...this.#columns]; }
    scan(...dst) {
      const row = this.#row();
      dst.forEach((d, i) => { if (Array.isArray(d)) d.splice(0, d.length, row[i]); });
      return [...row];
    }
    scanMap(dst) {
      this.#row().forEach((v, i) => { dst[this.#columns[i]] = { string: v === null ? '' : String(v), valid: v !== null }; });
    }
    scanStruct(dst) { assign(dst, Object.fromEntries(this.#row().map((v, i) => [this.#columns[i], v]))); }
  }
  // (only its time limit counts: a query can not be stopped from outside, because nothing else runs meanwhile)
  scans.withContext = function (ctx) {
    const until = ctx?.deadline();
    if (ctx?.err()) throw ctx.err();
    defer(this, 'deadline', [until?.[1] ? until[0].ms : null]);
    hidden(this, 'ctx', ctx);
    return this;
  };
  scans.context = function () { return this.ctx ?? new Context(); };
  scans.rows = function () { return new Rows(call(this, 'rowsRaw', [])); };
  patches.SelectQuery = scans;
  patches.Query = scans;

  // ---- events

  // The app of the event is the $app of its handler.
  patches.RouterEvent = {
    // A value without Dart objects is written here, and Dart only sends the bytes.
    json(status, data) {
      const t = encode(data === undefined ? null : data, PLAIN);
      if (isSpecial()) call(this, 'json', [status, data]);
      else call(this, 'jsonBytes', [status, bytesOf(utf8(t))]);
    },
    bindBody(dst) {
      if (dst instanceof HostObject) { call(this, 'bindBodyTo', [dst]); return; }
      const body = call(this, 'bindBody', []);
      if (dst !== undefined && dst !== null) assign(dst, body);
    },
  };

  // ---- the store

  // (a list or map is a copy: changes have to be set again)
  // Everything that is JSON is kept for all isolates of the server. The rest (a Dart object) is only in this one.
  const isShared = (v) => { const t = encode(v, PLAIN); return isSpecial() || v === undefined ? null : t; };
  patches.Store = {
    get(key) { const r = call(this, 'getShared', [key]); return typeof r === 'string' ? JSON.parse(r) : call(this, 'get', [key]); },
    set(key, value) {
      const t = isShared(value);
      if (t === null) call(this, 'set', [key, value], false, true); else call(this, 'setShared', [key, t]);
    },
    getOrSet(key, fn) {
      if (!this.has(key)) {
        const v = fn(), t = isShared(v);
        if (t === null) { call(this, 'set', [key, v], false, true); return v; }
        call(this, 'addShared', [key, t]);
      }
      return this.get(key);
    },
    setFunc(key, fn) { this.set(key, fn(this.get(key))); },
    getAll() { const r = call(this, 'getAll', []); for (const k in r.shared) r.local[k] = JSON.parse(r.shared[k]); return r.local; },
    values() { return Object.values(this.getAll()); },
    getOk(key) { return [this.get(key) ?? null, this.has(key)]; },
    setIfLessThanLimit(key, value, max) {
      const t = isShared(value);
      if (t !== null) return call(this, 'setIfLessThanLimitShared', [key, t, max]);
      if (!this.has(key) && this.length() >= max) return false;
      this.set(key, value);
      return true;
    },
  };

  // ---- contexts: the limit of one query is query.withContext(), the rest of Dart can not be stopped with them

  patches.App = {
    context() { return new Context(); },
    withContext() { return this; },
    onServe() { throw new Error('$app.onServe() is only for Dart code, use routerAdd(), routerUse() or onBootstrap()'); },
  };

  // ---- url.Values and http.Header: maps with methods

  class Values {
    get(k) { return this[k]?.[0] ?? ''; }
    has(k) { return Object.hasOwn(this, k); }
    set(k, v) { this[k] = [String(v)]; }
    add(k, v) { if (this.has(k)) this[k].push(String(v)); else this.set(k, v); }
    del(k) { delete this[k]; }
    encode() { return Object.keys(this).sort().flatMap((k) => this[k].map((v) => `${form(k)}=${form(v)}`)).join('&'); }
  }
  patches.GoURL = { query() { return Object.assign(new Values(), call(this, 'queryAll', [], true)); } };
  patches.Request = { context() { return new Context(); } };
  // ---------------------------------------------------------------- namespaces

  function namespace(name, pure, names) {
    const o = G[name] ?? {};
    for (const k of names) o[k] = (...args) => call(null, `${name}.${k}`, args, pure);
    def(name, o);
  }

  {
    const o = {};
    for (const k of ['exp', 'hashExp', 'not', 'and', 'or', 'in', 'notIn', 'like', 'orLike', 'notLike', 'orNotLike', 'exists',
      'notExists', 'between', 'notBetween']) {
      const type = /like/i.test(k) ? 'LikeExp' : 'Expression';
      o[k] = (...args) => create(type, '$dbx.' + k, args);
    }
    def('$dbx', o);
  }

  namespace('$mails', false, ['sendRecordPasswordReset', 'sendRecordVerification', 'sendRecordChangeEmail', 'sendRecordOTP', 'sendRecordAuthAlert', 'transport']);
  namespace('$security', true, ['md5', 'sha256', 'sha512', 'hs256', 'hs512', 'equal', 'randomString', 'randomStringByRegex',
    'randomStringWithAlphabet', 'pseudorandomString', 'pseudorandomStringWithAlphabet', 'parseUnverifiedJWT', 'parseJWT',
    'createJWT', 'encrypt', 'decrypt']);
  namespace('$filesystem', false, ['s3', 'local', 'fileFromPath', 'fileFromBytes', 'fileFromMultipart', 'fileFromURL']);
  namespace('$filepath', true, ['base', 'clean', 'dir', 'ext', 'fromSlash', 'isAbs', 'join', 'match', 'rel', 'split', 'splitList', 'toSlash']);
  namespace('$filepath', false, ['glob', 'walk', 'walkDir']);
  namespace('$os', false, ['exec', 'cmd', 'exit', 'getenv', 'dirFS', 'stat', 'readFile', 'writeFile', 'readDir', 'tempDir',
    'truncate', 'getwd', 'mkdir', 'mkdirAll', 'rename', 'remove', 'removeAll', 'openRoot', 'openInRoot']);
  G.$os.args = host(5, 'args');
  namespace('$apis', false, ['static', 'requireGuestOnly', 'requireAuth', 'requireSuperuserAuth', 'requireSuperuserOrOwnerAuth',
    'skipSuccessActivityLog', 'gzip', 'bodyLimit', 'recordAuthResponse', 'enrichRecord', 'enrichRecords']);
  {
    const load = (k) => (...args) => create('Renderer', '$template.' + k, args);
    def('$template', {
      addFuncs(funcs) { call(null, '$template.addFuncs', [funcs], false, true); return this; },
      addGlobals(values) { call(null, '$template.addGlobals', [values], false, true); return this; },
      view: (name) => call(null, '$template.view', [name]),
      loadFiles: (...files) => call(null, '$template.loadFiles', files),
      loadString: load('loadString'),
      loadFS: (...args) => call(null, '$template.loadFS', args),
    });
  }

  // ---- $http

  // This is the FormData of Go, the values are strings, numbers or files.
  class FormData {
    append(key, value) { if (Object.hasOwn(this, key)) this[key].push(value); else this[key] = [value]; }
    set(key, value) { this[key] = [value]; }
    delete(key) { delete this[key]; }
    get(key) { return Object.hasOwn(this, key) ? this[key][0] ?? null : null; }
    getAll(key) { return Object.hasOwn(this, key) ? this[key] : null; }
    has(key) { return Object.hasOwn(this, key) && this[key].length > 0; }
    keys() { return Object.keys(this); }
    values() { return Object.values(this).flat(); }
    entries() { return Object.entries(this).flatMap(([k, list]) => list.map((v) => [k, v])); }
  }
  def('FormData', FormData);

  const send = (params) => {
    const { data, body, headers, method, url, timeout } = params ?? {};
    return call(null, '$http.send', [{
      method: method === undefined ? 'GET' : toString(method),
      url: url === undefined ? '' : toString(url),
      timeout: Number(timeout) || 0,
      headers: headers ?? {},
      data: data && Object.keys(data).length > 0 ? data : undefined,
      form: body instanceof FormData ? body.entries() : undefined,
      body: body === undefined || body === null || body instanceof FormData ? undefined
        : body instanceof Uint8Array || isReader(body) ? body : toString(body),
    }]);
  };
  def('$http', { send });
  // (not enumerable: it is not part of PocketBase)
  hidden(G.$http, 'sendAsync', (params) => G.go(() => send(params)));

  // (the response never changes, so each part is only read once)
  const once = (k) => ({
    configurable: true,
    enumerable: true,
    get() {
      if (refId(this) === undefined) return undefined;
      const value = call(this, '.' + k, [], true);
      Object.defineProperty(this, k, { value, writable: true, enumerable: true, configurable: true });
      return value;
    },
    set(value) { Object.defineProperty(this, k, { value, writable: true, enumerable: true, configurable: true }); },
  });
  patches.HTTPResponse = {
    // (the keys are known, so that the result can be copied and written as JSON like an object)
    toJSON() {
      if (wire()) return marker('r', { i: refId(this) });
      return { json: this.json, headers: this.headers, cookies: this.cookies, raw: this.raw, body: this.body, statusCode: this.statusCode };
    },
  };
  Object.defineProperties(patches.HTTPResponse, Object.fromEntries(['json', 'headers', 'cookies', 'raw', 'body', 'statusCode'].map((k) => [k, once(k)])));

  // ---------------------------------------------------------------- functions of the Dart program

  const natives = new Map();
  def('$native', new Proxy(Object.freeze({}), {
    get(_, name) {
      if (typeof name !== 'string') return undefined;
      let f = natives.get(name);
      if (f === undefined) natives.set(name, f = (...args) => call(null, 'native', [name, args]));
      return f;
    },
  }));

  // ---------------------------------------------------------------- WebSocket

  const frameOf = (f) => typeof f === 'string' || f instanceof Uint8Array ? f : new Uint8Array(f);
  const listOf = (v) => (Array.isArray(v) ? v : [v]).map(String);
  const packet = (event, data) => stringify([String(event), data]);

  // Who gets a message. It is only data until something is sent.
  class SocketDestination {
    #to;
    constructor(to) { this.#to = to; }
    #with(more) { return new SocketDestination({ ...this.#to, ...more }); }
    get local() { return this.#with({ local: true }); }
    of(path) { return this.#with({ of: String(path) }); }
    to(rooms) { return this.#with({ rooms: listOf(rooms), users: undefined }); }
    toSocket(id) { return this.#with({ socket: String(id) }); }
    toUser(id, collection) { return this.toUsers([id], collection); }
    toUsers(ids, collection = 'users') { return this.#with({ users: [collection, listOf(ids)], rooms: undefined }); }
    except(room) { return this.#with({ except: [...(this.#to.except ?? []), String(room)] }); }
    exceptUser(id, collection = 'users') { return this.#with({ exceptUsers: [...(this.#to.exceptUsers ?? []), [collection, String(id)]] }); }
    send(frame) { defer(null, 'wsSend', [this.#to, frameOf(frame)]); }
    emit(event, data) { this.send(packet(event, data)); }
  }
  patches.App.ws = () => new SocketDestination({});

  // What upgrade() gave for each open connection. It is the same object in all its handlers.
  const socketData = new Map();
  patches.SocketClient = {
    get data() { return socketData.get(this.id); },
    get broadcast() { return new SocketDestination({ sender: this.id }); },
    get local() { return this.broadcast.local; },
    send(frame) { const f = frameOf(frame); defer(this, 'sendFrame', [f]); return f.length; },
    sendText(text) { return this.send(String(text)); },
    sendBinary(bytes) { return this.send(frameOf(bytes)); },
    emit(event, data) { this.send(packet(event, data)); },
    join(rooms) { defer(this, 'joinRooms', [listOf(rooms)]); },
    leave(rooms) { defer(this, 'leaveRooms', [listOf(rooms)]); },
    // (Dox holds what a slow client did not read yet, and closes the connection when it is too much)
    getBufferedAmount() { return 0; },
    cork(f) { f(); },
    terminate() { this.close(); },
  };
  for (const k of ['of', 'to', 'toSocket', 'toUser', 'toUsers', 'except', 'exceptUser']) {
    patches.SocketClient[k] = function (...args) { return this.broadcast[k](...args); };
  }
  def('routerAddWS', (path, route, ...middlewares) => {
    if (route === null || typeof route !== 'object') throw new TypeError('[routerAddWS] the handlers must be an object');
    const { events } = route;
    call(null, 'routerAddWS', [String(path), {
      upgrade: typeof route.upgrade === 'function' ? (e) => route.upgrade(e) : null,
      open: (ws, data) => { socketData.set(ws.id, data); return route.open?.(ws); },
      message: (ws, frame) => {
        if (!events || typeof frame !== 'string') return route.message?.(ws, frame);
        let p;
        try { p = JSON.parse(frame); } catch { ws.close(1007, 'Invalid JSON'); return; }
        if (!Array.isArray(p) || typeof p[0] !== 'string' || !Object.hasOwn(events, p[0])) { ws.close(1008, 'Unknown event'); return; }
        return events[p[0]](ws, p[1]);
      },
      close: (ws, code, reason) => {
        const { id } = ws, end = () => { socketData.delete(id); };
        let r;
        try { r = route.close?.(ws, code, reason); } catch (e) { end(); throw e; }
        if (typeof r?.then === 'function') return r.then(end, (e) => { end(); throw e; });
        end();
      },
    }, middlewares], false, true);
  });

  // ---------------------------------------------------------------- hooks, router and cron

  for (const name of host(5, 'hooks')) {
    def(name, (handler, ...tags) => { bindHook(name, handler, tags, '', 0); });
    // $app.onX(...tags).bindFunc(handler)
    patches.App[name] = (...tags) => ({
      bindFunc(f) { return this.bind({ func: f }); },
      bind(h) {
        const id = h.id || `js${++lastHook}`;
        bindHook(name, h.func, tags, id, h.priority ?? 0);
        return id;
      },
      unbind(...ids) { call(null, 'unbind', [name, ids.map(String)]); },
      unbindAll() { call(null, 'unbind', [name, null]); },
    });
  }
  let lastHook = 0;
  const bindHook = (name, f, tags, id, priority) => {
    host(6, [name, handlerOf(f, name), tags, id, priority, name === 'onRecordEnrich' && canBatch(f)]);
  };
  const handlerOf = (f, name) => {
    if (typeof f !== 'function') throw new TypeError(`[${name}] the handler must be a function`);
    return f;
  };
  def('routerAdd', (method, path, handler, ...middlewares) => {
    if (handler === undefined || handler === null) throw new Error('[routerAdd] failed to wrap handler: handler must be non-nil');
    call(null, 'routerAdd', [String(method), String(path), handler, middlewares], false, true);
  });
  def('routerUse', (...middlewares) => { call(null, 'routerUse', [middlewares], false, true); });
  def('cronAdd', (jobId, expression, handler) => {
    call(null, 'cronAdd', [String(jobId), String(expression), handlerOf(handler, 'cronAdd')], false, true);
  });
  def('cronRemove', (jobId) => { call(null, 'cronRemove', [String(jobId)]); });

  // A handler can set $app: that only counts until it ends.
  let rootApp;
  Object.defineProperty(G, '$app', {
    enumerable: true,
    configurable: true,
    get() { const s = scope(); return s === undefined ? rootApp : s.app; },
    set(v) { const s = scope(); if (s === undefined) rootApp = v; else s.app = v; },
  });
  hidden(G, '__setApp', (a) => { rootApp = a; });
  hidden(G, '__result', (id, v) => { call(null, '__result', [id, v], false, true); });
  hidden(G, '__set', (a) => { const [name, value] = a; G[name] = value; });
  if (host(5, 'migrations')) def('migrate', (up, down) => { call(null, 'migrate', [up ?? null, down ?? null], false, true); });

  // ---------------------------------------------------------------- things of Node.js and the browser

  const print = (level) => (...args) => { host(OP_LOG, [level, format(...args)]); };
  const inspect = (v) => {
    if (typeof v === 'string') return v;
    if (typeof v === 'function') return `[Function: ${v.name || 'anonymous'}]`;
    if (v === null || typeof v !== 'object') return typeof v === 'symbol' ? v.toString() : String(v);
    if (v instanceof Error) return v.stack ? `${v instanceof GoError ? 'GoError: ' + v.message : v}\n${v.stack}`.trim() : String(v);
    try { return stringify(v) ?? String(v); } catch { return String(v); }
  };
  function format(f, ...args) {
    if (typeof f === 'string' && args.length > 0) {
      f = f.replace(/%[sdifjoO%]/g, (m) => {
        if (m === '%%') return '%';
        if (args.length === 0) return m;
        const v = args.shift();
        return m === '%s' ? inspect(v) : m === '%d' ? String(Number(v)) : m === '%i' ? String(parseInt(v, 10))
          : m === '%f' ? String(parseFloat(v)) : stringify(v) ?? 'undefined';
      });
    }
    return [f, ...args].map(inspect).join(' ');
  }
  hidden(G, 'console', { log: print('log'), error: print('error'), warn: print('warn'), info: print('info'), debug: print('debug'), trace: print('debug') });
  console.assert = (ok, ...args) => { if (!ok) console.error('Assertion failed', ...args); };

  let timers = 0;
  const timer = (repeat) => (fn, ms = 0, ...args) => {
    const id = ++timers;
    call(null, 'timer', [id, Math.max(0, Number(ms) || 0), repeat, args.length ? () => fn(...args) : fn], true, true);
    return id;
  };
  const clear = (id) => { if (id !== undefined && id !== null) call(null, 'clearTimer', [Number(id)], true); };
  const util = {
    setTimeout: timer(false), setInterval: timer(true), setImmediate: (fn, ...args) => util.setTimeout(fn, 0, ...args),
    clearTimeout: clear, clearInterval: clear, clearImmediate: clear,
    // Runs fn next to this script, so that its blocking calls do not hold this one up:
    // `const [a, b] = await Promise.all([go(() => $http.send(x)), go(() => $http.send(y))])`
    go: (fn) => new Promise((resolve, reject) => {
      util.setTimeout(async () => { try { resolve(await fn()); } catch (e) { reject(e); } });
    }),
    structuredClone: (v) => JSON.parse(stringify(v)),
    TextEncoder: class TextEncoder {
      get encoding() { return 'utf-8'; }
      encode(s = '') { return utf8(String(s)); }
    },
    TextDecoder: class TextDecoder {
      get encoding() { return 'utf-8'; }
      decode(b) { return b === undefined ? '' : text(b instanceof ArrayBuffer ? new Uint8Array(b) : new Uint8Array(b.buffer, b.byteOffset, b.byteLength)); }
    },
  };

  // ---- URL

  const unplus = (s) => { try { return decodeURIComponent(s.replace(/\+/g, ' ')); } catch { return s; } };
  const form = (s) => encodeURIComponent(s).replace(/%20/g, '+').replace(/[!'()~]/g, (c) => '%' + c.charCodeAt(0).toString(16).toUpperCase());
  class URLSearchParams {
    #list = [];
    #changed = null;
    constructor(init = '', changed = null) {
      if (typeof init === 'string') {
        for (const p of init.replace(/^\?/, '').split('&')) {
          if (p === '') continue;
          const i = p.indexOf('=');
          this.#list.push(i < 0 ? [unplus(p), ''] : [unplus(p.slice(0, i)), unplus(p.slice(i + 1))]);
        }
      } else if (init !== null && init !== undefined) {
        for (const [k, v] of init[Symbol.iterator] ? init : Object.entries(init)) this.#list.push([String(k), String(v)]);
      }
      this.#changed = changed;
    }
    get size() { return this.#list.length; }
    get(k) { return this.#list.find((p) => p[0] === k)?.[1] ?? null; }
    getAll(k) { return this.#list.filter((p) => p[0] === k).map((p) => p[1]); }
    has(k) { return this.#list.some((p) => p[0] === k); }
    append(k, v) { this.#list.push([String(k), String(v)]); this.#changed?.(); }
    delete(k) { this.#list = this.#list.filter((p) => p[0] !== k); this.#changed?.(); }
    set(k, v) {
      const i = this.#list.findIndex((p) => p[0] === k);
      if (i < 0) { this.append(k, v); return; }
      this.#list = this.#list.filter((p, j) => p[0] !== k || j === i);
      this.#list[i][1] = String(v);
      this.#changed?.();
    }
    sort() { this.#list.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0)); this.#changed?.(); }
    forEach(fn) { for (const [k, v] of this.#list) fn(v, k, this); }
    keys() { return this.#list.map((p) => p[0])[Symbol.iterator](); }
    values() { return this.#list.map((p) => p[1])[Symbol.iterator](); }
    entries() { return this.#list.map((p) => [...p])[Symbol.iterator](); }
    [Symbol.iterator]() { return this.entries(); }
    toString() { return this.#list.map(([k, v]) => `${form(k)}=${form(v)}`).join('&'); }
    toJSON() { return this.toString(); }
  }
  const PORTS = { 'http:': '80', 'https:': '443', 'ws:': '80', 'wss:': '443', 'ftp:': '21' };
  class URL {
    constructor(url, base) {
      const p = call(null, 'url.parse', [String(url), base === undefined ? '' : String(base)], true);
      if (p === null) throw new TypeError(`Invalid URL: ${url}`);
      [this.protocol, this.username, this.password, this.hostname, this.port, this.pathname, this.search, this.hash] = p;
      if (PORTS[this.protocol] === this.port) this.port = '';
      const params = new URLSearchParams(this.search, () => { const s = params.toString(); this.search = s && '?' + s; });
      hidden(this, 'searchParams', params);
    }
    get host() { return this.hostname + (this.port && ':' + this.port); }
    get origin() { return `${this.protocol}//${this.host}`; }
    get href() {
      const user = this.username && this.username + (this.password && ':' + this.password) + '@';
      return `${this.protocol}//${user}${this.host}${this.pathname}${this.search}${this.hash}`;
    }
    toString() { return this.href; }
    toJSON() { return this.href; }
    static canParse(url, base) { try { new URL(url, base); return true; } catch { return false; } }
  }
  util.URL = URL;
  util.URLSearchParams = URLSearchParams;

  // ---- Buffer

  const latin1 = (b) => { let s = ''; for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode.apply(null, b.subarray(i, i + 8192)); return s; };
  class Buffer extends Bytes {
    static get [Symbol.species]() { return Buffer; }
    static from(v, encoding = 'utf8', length) {
      if (typeof v === 'string') {
        switch (String(encoding).toLowerCase()) {
          case 'hex': return Buffer.from((v.match(/[0-9a-f]{2}/gi) ?? []).map((x) => parseInt(x, 16)));
          case 'base64': case 'base64url': {
            const s = atob(v.replace(/-/g, '+').replace(/_/g, '/').replace(/[^A-Za-z0-9+/]/g, ''));
            return Buffer.from(s, 'latin1');
          }
          case 'latin1': case 'binary': case 'ascii': {
            const b = new Buffer(v.length);
            for (let i = 0; i < v.length; i++) b[i] = v.charCodeAt(i);
            return b;
          }
          default: { const u = utf8(v); return new Buffer(u.buffer, u.byteOffset, u.length); }
        }
      }
      if (v instanceof ArrayBuffer) return new Buffer(v, encoding === 'utf8' ? 0 : encoding, length);
      const b = new Buffer(v.length);
      b.set(v);
      return b;
    }
    static alloc(n, fill = 0) { return new Buffer(n).fill(fill); }
    static allocUnsafe(n) { return new Buffer(n); }
    static isBuffer(v) { return v instanceof Buffer; }
    static byteLength(v, encoding) { return typeof v === 'string' ? Buffer.from(v, encoding).length : v.byteLength; }
    static concat(list, total = list.reduce((n, b) => n + b.length, 0)) {
      const out = Buffer.alloc(total);
      let at = 0;
      for (const b of list) { out.set(b.subarray(0, total - at), at); at += b.length; if (at >= total) break; }
      return out;
    }
    static compare(a, b) {
      for (let i = 0; i < a.length && i < b.length; i++) if (a[i] !== b[i]) return a[i] < b[i] ? -1 : 1;
      return Math.sign(a.length - b.length);
    }
    toString(encoding = 'utf8', start = 0, end = this.length) {
      const b = this.subarray(start, end);
      switch (String(encoding).toLowerCase()) {
        case 'hex': return Array.from(b, (x) => pad(x.toString(16))).join('');
        case 'base64': return btoa(latin1(b));
        case 'base64url': return btoa(latin1(b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
        case 'latin1': case 'binary': case 'ascii': return latin1(b);
        default: return text(b);
      }
    }
    equals(b) { return Buffer.compare(this, b) === 0; }
    compare(b) { return Buffer.compare(this, b); }
    slice(a, b) { return this.subarray(a, b); }
    write(s, at = 0) { const b = utf8(String(s)).subarray(0, this.length - at); this.set(b, at); return b.length; }
    toJSON() { return wire() ? super.toJSON() : { type: 'Buffer', data: Array.from(this) }; }
  }
  util.Buffer = Buffer;

  // ---- process

  const process = host(5, 'process');
  process.cwd = () => G.$os.getwd();
  process.exit = (code = 0) => G.$os.exit(code);
  process.nextTick = (fn, ...args) => queueMicrotask(() => fn(...args));
  process.hrtime = () => { const n = performance.now(); return [Math.floor(n / 1000), Math.floor((n % 1000) * 1e6)]; };
  util.process = process;

  for (const k of Object.keys(util)) hidden(G, k, util[k]);

  // ---- modules, each loaded once for an isolate: CommonJS with require(), and ES modules with import

  const core = {
    console: () => G.console, process: () => process, url: () => ({ URL, URLSearchParams }),
    buffer: () => ({ Buffer }), util: () => ({ format, inspect }),
  };
  const coreOf = (name) => {
    const short = name.replace(/^node:/, '');
    return Object.hasOwn(core, short) ? core[short] : undefined;
  };
  const found = new Map();
  // [file, its folder]
  const resolve = (name, from, esm) => {
    const key = `${esm ? 'i' : 'r'}\n${from}\n${name}`;
    let r = found.get(key);
    if (r === undefined) found.set(key, r = call(null, 'resolve', [name, from, esm]));
    return r;
  };
  const modules = new Map();
  function load(name, from) {
    const ours = coreOf(name);
    if (ours !== undefined) return ours();
    const [file, dir] = resolve(name, from, false);
    const known = modules.get(file);
    if (known !== undefined) return known.exports;
    const module = { exports: {}, id: file, filename: file, loaded: false };
    modules.set(file, module);
    try {
      const source = call(null, 'readModule', [file]);
      if (file.endsWith('.json')) module.exports = JSON.parse(source);
      else if (__isModule(source)) module.exports = __await(__import(file));
      else {
        // (on the first line, so that the line numbers stay right)
        const fn = __compile(`(function (exports, require, module, __filename, __dirname) {${source}\n})`, file);
        fn.call(module.exports, module.exports, requireFrom(dir), module, file, dir);
      }
    } catch (e) {
      modules.delete(file);
      throw e;
    }
    module.loaded = true;
    return module.exports;
  }
  const requireFrom = (dir) => {
    const f = (name) => {
      if (typeof name !== 'string' || name === '') throw new TypeError('The module name must be a string');
      return load(name, dir);
    };
    f.cache = modules;
    return f;
  };

  // A module for something that is none: its value is the default export, and each of its names is one too.
  function wrapped(name) {
    const value = load(name, '');
    const names = value === null || (typeof value !== 'object' && typeof value !== 'function') ? []
      : Object.keys(value).filter((k) => k !== 'default' && /^[\p{ID_Start}$_][\p{ID_Continue}$]*$/u.test(k));
    return `const m = __cjs(${stringify(name)}); export default m;`
      + `const {${names.map((k, i) => `${k}: $${i}`)}} = m; export {${names.map((k, i) => `$${i} as ${k}`)}};`;
  }
  const scriptsDir = host(5, 'scriptsDir') ?? '';
  // What QuickJS asks for, see "ES modules" in native/pd_js.c.
  hidden(G, '__module', (what, file, arg) => {
    switch (what) {
      case 'name': {
        if (coreOf(arg) !== undefined) return arg;
        const dir = /[\\/]/.test(file) ? file.replace(/[\\/][^\\/]*$/, '') || '/' : scriptsDir;
        return resolve(arg, dir, true)[0];
      }
      case 'source': {
        if (coreOf(file) !== undefined) return wrapped(file);
        const source = call(null, 'readModule', [file]);
        if (file.endsWith('.json')) return `export default ${source}`;
        return file.endsWith('.mjs') || (!file.endsWith('.cjs') && __isModule(source)) ? source : wrapped(file);
      }
      case 'meta': {
        const path = /[\\/]/.test(file) ? file : `${scriptsDir}/${file}`;
        arg.filename = path;
        arg.dirname = path.replace(/[\\/][^\\/]*$/, '');
        arg.url = `file://${encodeURI(path)}`;
      }
    }
  });
  hidden(G, '__cjs', (name) => load(name, ''));
  hidden(G, 'require', requireFrom(''));
  hidden(G, '__hooks', host(5, 'hooksDir'));
  for (const k of Object.keys(G)) if (k.startsWith('__')) Object.defineProperty(G, k, { enumerable: false });
})();
delete globalThis.__host;
