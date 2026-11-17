/* The JSON editor of MyBoard: the part shared by the node and osascript backends of install.sh
   (installer/json/node.js and jxa.js add the file I/O). installer/json/engine.py is the same
   editor in Python. build.mjs embeds them in install.sh, so they hold no single quote.

   engine(args, io) returns the lines install.sh reads:
     merge   FILE OUT TEMPLATE   "changed RECORD" or "same RECORD"
     unmerge FILE OUT            "kept WHERE" lines, then "changed" or "same"
     same    FILE OTHER          "same" when the two hold the same JSON, else "differ"
     drop    FILE OUT PATH       what RECORD added under the dotted PATH taken back, as unmerge
                                 does: "kept WHERE" lines, then "changed RECORD" or "same RECORD",
                                 RECORD less those ops
   or "error REASON". OUT ("-" for none) is written only on "changed"; install.sh renames it
   over FILE. The record so far and the NAME=VALUE pairs come from io.input(), which reads them
   from the environment (MYBOARD_JSON_RECORD, "-" for none, and MYBOARD_JSON_VAR_<NAME>), never
   from argv, where ps would show anyone the token they can hold.
   RECORD is {"ops": [...]}, what MyBoard wrote, so unmerge can take exactly that back:
     mkobj / mkarr PATH         an object or array MyBoard created (removed once empty)
     add PATH VALUE             a value MyBoard added
     set PATH BEFORE VALUE      a value MyBoard replaced (BEFORE goes back)
     item PATH MATCH VALUE      an array item MyBoard added
     item-set PATH MATCH BEFORE VALUE   an array item MyBoard replaced in place
   A value goes back or away only while it still equals what MyBoard wrote; anything changed
   since is left alone and reported as kept.

   The template is JSON. {{NAME}} in its strings is replaced by NAME=VALUE after parsing, so a
   value is data and can never change the JSON around it. An array item may carry
   "$match": "field=value" (equal) or "field~text" (contains): it then replaces the item it
   matches instead of being added beside it.

   A file is refused, never rewritten, when rewriting would lose something: comments or other
   non-JSON, duplicate keys, a number JavaScript would write differently (1.0, 1e5, integers
   past 2^53), integer-like keys JavaScript would move, or a value of another type where the
   template needs an object or array. */

function Refusal(message) { this.message = message; }

var own = function (o, k) { return Object.prototype.hasOwnProperty.call(o, k); };
var isObject = function (v) { return v !== null && typeof v === "object" && !Array.isArray(v); };
var kindOf = function (v) {
  if (v === null) return "null";
  if (Array.isArray(v)) return "an array";
  if (isObject(v)) return "an object";
  return (typeof v === "string" ? "a string" : typeof v === "number" ? "a number" : "a " + typeof v);
};
var where = function (path) { return path.length ? path.join(".") : "the top level"; };
var canon = function (v) {
  if (Array.isArray(v)) return "[" + v.map(canon).join(",") + "]";
  if (isObject(v)) {
    return "{" + Object.keys(v).sort().map(function (k) { return JSON.stringify(k) + ":" + canon(v[k]); }).join(",") + "}";
  }
  return JSON.stringify(v);
};
var same = function (a, b) { return canon(a) === canon(b); };
var isIndex = function (k) { return /^(0|[1-9][0-9]*)$/.test(k) && Number(k) < 4294967295; };

/* Refuse what JSON.parse would accept but a rewrite would change. */
function scan(text) {
  var stack = [], i = 0, n = text.length, number = /-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/g;
  while (i < n) {
    var c = text.charAt(i);
    if (c === "\"") {
      var j = i + 1;
      while (j < n && text.charAt(j) !== "\"") j += text.charAt(j) === "\\" ? 2 : 1;
      var k = j + 1;
      while (k < n && " \t\r\n".indexOf(text.charAt(k)) !== -1) k++;
      var top = stack[stack.length - 1];
      if (top && text.charAt(k) === ":") {
        var key = JSON.parse(text.slice(i, j + 1));
        if (own(top.seen, key)) throw new Refusal("the key \"" + key + "\" appears twice in one object");
        top.seen[key] = true;
        top.keys.push(key);
      }
      i = j + 1;
    } else if (c === "{") {
      stack.push({ keys: [], seen: Object.create(null) });
      i++;
    } else if (c === "[") {
      stack.push(null);
      i++;
    } else if (c === "}" || c === "]") {
      var closed = stack.pop();
      if (closed) {
        var ints = closed.keys.filter(isIndex).sort(function (a, b) { return Number(a) - Number(b); });
        var order = ints.concat(closed.keys.filter(function (x) { return !isIndex(x); }));
        for (var x = 0; x < order.length; x++) {
          if (order[x] !== closed.keys[x]) throw new Refusal("its key \"" + closed.keys[x] + "\" would move: JavaScript puts integer-like keys first");
        }
      }
      i++;
    } else if (c === "-" || (c >= "0" && c <= "9")) {
      number.lastIndex = i;
      var token = number.exec(text)[0];
      if (String(Number(token)) !== token) throw new Refusal("the number " + token + " would be rewritten as " + String(Number(token)));
      i += token.length;
    } else {
      i++;
    }
  }
}

function load(io, file) {
  if (!io.exists(file)) return { text: null, root: {} };
  var text = io.read(file), root;
  if (!text.trim()) return { text: text, root: {} };
  try {
    root = JSON.parse(text);
  } catch (e) {
    throw new Refusal("it is not plain JSON (comments or trailing commas?): " + e.message);
  }
  scan(text);
  return { text: text, root: root };
}

function substitute(v, vars) {
  if (typeof v === "string") {
    return v.replace(/\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}/g, function (m, name) {
      if (!own(vars, name)) throw new Refusal("the template uses {{" + name + "}}, which was not given");
      return vars[name];
    });
  }
  if (Array.isArray(v)) return v.map(function (x) { return substitute(x, vars); });
  if (isObject(v)) {
    var out = {};
    Object.keys(v).forEach(function (k) { out[substitute(k, vars)] = substitute(v[k], vars); });
    return out;
  }
  return v;
}

function matches(spec, item) {
  var m = /^([^=~]+)([=~])([\s\S]*)$/.exec(spec);
  if (!m) throw new Refusal("bad $match \"" + spec + "\"");
  if (!isObject(item) || typeof item[m[1]] !== "string") return false;
  return m[2] === "=" ? item[m[1]] === m[3] : item[m[1]].indexOf(m[3]) !== -1;
}

function findItem(arr, spec, value) {
  for (var i = 0; i < arr.length; i++) {
    if (spec ? matches(spec, arr[i]) : same(arr[i], value)) return i;
  }
  return -1;
}

function samePath(a, b) { return a.length === b.length && a.every(function (k, i) { return k === b[i]; }); }

function findOp(ops, kinds, path, spec, value) {
  for (var i = 0; i < ops.length; i++) {
    var op = ops[i];
    if (kinds.indexOf(op.op) === -1 || !samePath(op.path, path)) continue;
    if (op.op === "item" || op.op === "item-set") {
      if ((op.match || null) !== spec) continue;
      if (!spec && !same(op.value, value)) continue;
    }
    return op;
  }
  return null;
}

function mergeItem(arr, item, path, ops) {
  var spec = isObject(item) && typeof item.$match === "string" ? item.$match : null, value = item;
  if (spec) {
    value = {};
    Object.keys(item).forEach(function (k) { if (k !== "$match") value[k] = item[k]; });
  }
  var i = findItem(arr, spec, value), mine = findOp(ops, ["item", "item-set"], path, spec, value);
  if (i === -1) {
    arr.push(value);
    if (mine) mine.value = value;
    else ops.push({ op: "item", path: path, match: spec, value: value });
  } else if (!same(arr[i], value)) {
    if (mine) mine.value = value;
    else ops.push({ op: "item-set", path: path, match: spec, before: arr[i], value: value });
    arr[i] = value;
  }
}

function merge(base, template, path, ops) {
  Object.keys(template).forEach(function (key) {
    var p = path.concat([key]), t = template[key], has = own(base, key);
    if (isObject(t) || Array.isArray(t)) {
      var want = isObject(t) ? "an object" : "an array";
      if (!has) {
        base[key] = isObject(t) ? {} : [];
        if (!findOp(ops, ["mkobj", "mkarr"], p)) ops.push({ op: isObject(t) ? "mkobj" : "mkarr", path: p });
      } else if (kindOf(base[key]) !== want) {
        throw new Refusal(where(p) + " is " + kindOf(base[key]) + " in the file, where MyBoard needs " + want);
      }
      if (isObject(t)) merge(base[key], t, p, ops);
      else t.forEach(function (item) { mergeItem(base[key], item, p, ops); });
      return;
    }
    var mine = findOp(ops, ["add", "set"], p);
    if (!has) {
      base[key] = t;
      if (mine) mine.value = t;
      else ops.push({ op: "add", path: p, value: t });
    } else if (!same(base[key], t)) {
      if (isObject(base[key]) || Array.isArray(base[key])) {
        throw new Refusal(where(p) + " is " + kindOf(base[key]) + " in the file, where MyBoard writes " + kindOf(t));
      }
      if (mine) mine.value = t;
      else ops.push({ op: "set", path: p, before: base[key], value: t });
      base[key] = t;
    }
  });
}

function at(root, path) {
  var cur = root;
  for (var i = 0; i < path.length; i++) {
    if (!isObject(cur) || !own(cur, path[i])) return undefined;
    cur = cur[path[i]];
  }
  return cur;
}

function unmerge(root, ops, kept) {
  for (var x = ops.length - 1; x >= 0; x--) {
    var op = ops[x], key = op.path[op.path.length - 1], parent = at(root, op.path.slice(0, -1));
    if (op.op === "item" || op.op === "item-set") {
      var arr = at(root, op.path);
      if (!Array.isArray(arr)) continue;
      var i = findItem(arr, op.match || null, op.value);
      if (i === -1) continue;
      if (!same(arr[i], op.value)) {
        kept.push(where(op.path) + (op.match ? " item " + op.match : " item"));
        continue;
      }
      if (op.op === "item") arr.splice(i, 1);
      else arr[i] = op.before;
      continue;
    }
    if (!isObject(parent) || !own(parent, key)) continue;
    var v = parent[key];
    if (op.op === "mkobj" || op.op === "mkarr") {
      if ((op.op === "mkobj" && isObject(v) && !Object.keys(v).length) || (op.op === "mkarr" && Array.isArray(v) && !v.length)) {
        delete parent[key];
      }
    } else if (!same(v, op.value)) {
      kept.push(where(op.path));
    } else if (op.op === "add") {
      delete parent[key];
    } else {
      parent[key] = op.before;
    }
  }
}

function engine(args, io) {
  try {
    var mode = args[0], file = args[1], out = args[2], loaded = load(io, file), root = loaded.root;
    if (mode === "same") return canon(root) === canon(load(io, out).root) ? "same" : "differ";
    if (!isObject(root)) throw new Refusal("its top level is " + kindOf(root) + ", not an object");
    var start = canon(root), record, lines = [], input = io.input();
    if (mode === "merge") {
      var template = substitute(JSON.parse(args[3]), input.vars);
      if (!isObject(template)) throw new Refusal("the template is not an object");
      record = input.record === "-" ? { ops: [] } : JSON.parse(input.record);
      merge(root, template, [], record.ops);
    } else if (mode === "drop") {
      var prefix = String(args[3]).split("."), under = [], rest = [], dropped = [];
      record = input.record === "-" ? { ops: [] } : JSON.parse(input.record);
      record.ops.forEach(function (op) {
        (prefix.every(function (k, i) { return op.path[i] === k; }) ? under : rest).push(op);
      });
      unmerge(root, under, dropped);
      dropped.forEach(function (k) { lines.push("kept " + k); });
      record = { ops: rest };
    } else if (mode === "unmerge") {
      record = JSON.parse(input.record);
      var kept = [];
      unmerge(root, record.ops, kept);
      kept.forEach(function (k) { lines.push("kept " + k); });
    } else {
      throw new Refusal("unknown mode " + mode);
    }
    var changed = (loaded.text === null && mode !== "drop") || canon(root) !== start;
    if (changed && out !== "-") io.write(out, JSON.stringify(root, null, 2) + "\n", file);
    lines.push((changed ? "changed" : "same") + (mode === "merge" || mode === "drop" ? " " + JSON.stringify(record) : ""));
    return lines.join("\n");
  } catch (e) {
    var why = e instanceof Refusal ? e.message : "the JSON tool failed: " + (e && e.message ? e.message : String(e));
    return "error " + String(why).replace(/[\r\n]+/g, " ");
  }
}
