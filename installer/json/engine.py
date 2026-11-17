# The JSON editor of install.sh in Python: the same protocol, record and rules as core.js, for
# machines without node. build.mjs embeds this in install.sh, so it holds no single quote. As in
# core.js, the record and the NAME=VALUE pairs come from the environment, never from argv.
# Python keeps key order and big integers, so it refuses only numbers it would write differently
# (1e5, 1.10, -0), duplicate keys, NaN or Infinity, and text it cannot write back as UTF-8.
import json, os, re, sys

class Refusal(Exception):
    pass

def kind(v):
    if v is None: return "null"
    if isinstance(v, bool): return "a boolean"
    if isinstance(v, list): return "an array"
    if isinstance(v, dict): return "an object"
    if isinstance(v, str): return "a string"
    return "a number"

def where(path):
    return ".".join(path) if path else "the top level"

def canon(v):
    return json.dumps(v, sort_keys=True, separators=(",", ":"), ensure_ascii=False)

def same(a, b):
    return canon(a) == canon(b)

def pairs(items):
    obj = {}
    for k, v in items:
        if k in obj:
            raise Refusal("the key \"%s\" appears twice in one object" % k)
        obj[k] = v
    return obj

def as_int(token):
    value = int(token)
    if str(value) != token:
        raise Refusal("the number %s would be rewritten as %s" % (token, value))
    return value

def as_float(token):
    value = float(token)
    if json.dumps(value) != token:
        raise Refusal("the number %s would be rewritten as %s" % (token, json.dumps(value)))
    return value

def no_constant(token):
    raise Refusal("%s is not JSON" % token)

def load(path):
    if not os.path.exists(path):
        return None, {}
    try:
        text = open(path, "rb").read().decode("utf-8")
    except UnicodeDecodeError:
        raise Refusal("it is not valid UTF-8")
    if not text.strip():
        return text, {}
    try:
        root = json.loads(text, object_pairs_hook=pairs, parse_int=as_int, parse_float=as_float, parse_constant=no_constant)
    except ValueError as e:
        raise Refusal("it is not plain JSON (comments or trailing commas?): %s" % e)
    return text, root

def substitute(v, names):
    if isinstance(v, str):
        def put(m):
            if m.group(1) not in names:
                raise Refusal("the template uses {{%s}}, which was not given" % m.group(1))
            return names[m.group(1)]
        return re.sub(r"\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}", put, v)
    if isinstance(v, list):
        return [substitute(x, names) for x in v]
    if isinstance(v, dict):
        return dict((substitute(k, names), substitute(x, names)) for k, x in v.items())
    return v

def matches(spec, item):
    m = re.match(r"^([^=~]+)([=~])(.*)$", spec, re.S)
    if not m:
        raise Refusal("bad $match \"%s\"" % spec)
    if not isinstance(item, dict) or not isinstance(item.get(m.group(1)), str):
        return False
    field = item[m.group(1)]
    return field == m.group(3) if m.group(2) == "=" else m.group(3) in field

def find_item(arr, spec, value):
    for i, x in enumerate(arr):
        if (matches(spec, x) if spec else same(x, value)):
            return i
    return -1

def find_op(ops, kinds, path, spec=None, value=None):
    for op in ops:
        if op["op"] not in kinds or op["path"] != path:
            continue
        if op["op"] in ("item", "item-set"):
            if op.get("match") != spec:
                continue
            if not spec and not same(op["value"], value):
                continue
        return op
    return None

def merge_item(arr, item, path, ops):
    spec = item.get("$match") if isinstance(item, dict) and isinstance(item.get("$match"), str) else None
    value = dict((k, x) for k, x in item.items() if k != "$match") if spec else item
    i = find_item(arr, spec, value)
    mine = find_op(ops, ("item", "item-set"), path, spec, value)
    if i == -1:
        arr.append(value)
        if mine: mine["value"] = value
        else: ops.append({"op": "item", "path": path, "match": spec, "value": value})
    elif not same(arr[i], value):
        if mine: mine["value"] = value
        else: ops.append({"op": "item-set", "path": path, "match": spec, "before": arr[i], "value": value})
        arr[i] = value

def merge(base, template, path, ops):
    for key, t in template.items():
        p = path + [key]
        has = key in base
        if isinstance(t, (dict, list)):
            want = "an object" if isinstance(t, dict) else "an array"
            if not has:
                base[key] = {} if isinstance(t, dict) else []
                if not find_op(ops, ("mkobj", "mkarr"), p):
                    ops.append({"op": "mkobj" if isinstance(t, dict) else "mkarr", "path": p})
            elif kind(base[key]) != want:
                raise Refusal("%s is %s in the file, where MyBoard needs %s" % (where(p), kind(base[key]), want))
            if isinstance(t, dict):
                merge(base[key], t, p, ops)
            else:
                for item in t:
                    merge_item(base[key], item, p, ops)
            continue
        mine = find_op(ops, ("add", "set"), p)
        if not has:
            base[key] = t
            if mine: mine["value"] = t
            else: ops.append({"op": "add", "path": p, "value": t})
        elif not same(base[key], t):
            if isinstance(base[key], (dict, list)):
                raise Refusal("%s is %s in the file, where MyBoard writes %s" % (where(p), kind(base[key]), kind(t)))
            if mine: mine["value"] = t
            else: ops.append({"op": "set", "path": p, "before": base[key], "value": t})
            base[key] = t

def at(root, path):
    cur = root
    for k in path:
        if not isinstance(cur, dict) or k not in cur:
            return None, False
        cur = cur[k]
    return cur, True

def unmerge(root, ops, kept):
    for op in reversed(ops):
        if op["op"] in ("item", "item-set"):
            arr, found = at(root, op["path"])
            if not found or not isinstance(arr, list):
                continue
            i = find_item(arr, op.get("match"), op["value"])
            if i == -1:
                continue
            if not same(arr[i], op["value"]):
                kept.append(where(op["path"]) + (" item " + op["match"] if op.get("match") else " item"))
                continue
            if op["op"] == "item": del arr[i]
            else: arr[i] = op["before"]
            continue
        parent, found = at(root, op["path"][:-1])
        key = op["path"][-1]
        if not found or not isinstance(parent, dict) or key not in parent:
            continue
        v = parent[key]
        if op["op"] in ("mkobj", "mkarr"):
            if (op["op"] == "mkobj" and v == {}) or (op["op"] == "mkarr" and v == []):
                del parent[key]
        elif not same(v, op["value"]):
            kept.append(where(op["path"]))
        elif op["op"] == "add":
            del parent[key]
        else:
            parent[key] = op["before"]

def write(out, text, source):
    try:
        data = text.encode("utf-8")
    except UnicodeEncodeError:
        raise Refusal("it holds text that cannot be written back as UTF-8")
    mode = 0o600
    try:
        mode = os.stat(source).st_mode & 0o7777
    except OSError:
        pass
    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    os.chmod(out, mode)

def engine(args):
    mode, path, out = args[0], args[1], args[2]
    text, root = load(path)
    if mode == "same":
        return "same" if canon(root) == canon(load(out)[1]) else "differ"
    if not isinstance(root, dict):
        raise Refusal("its top level is %s, not an object" % kind(root))
    start = canon(root)
    lines = []
    record_text = os.environ.get("MYBOARD_JSON_RECORD") or "-"
    if mode == "merge":
        prefix = "MYBOARD_JSON_VAR_"
        names = dict((k[len(prefix):], v) for k, v in os.environ.items() if k.startswith(prefix))
        template = substitute(json.loads(args[3]), names)
        if not isinstance(template, dict):
            raise Refusal("the template is not an object")
        record = {"ops": []} if record_text == "-" else json.loads(record_text)
        merge(root, template, [], record["ops"])
    elif mode == "drop":
        prefix = args[3].split(".")
        record = {"ops": []} if record_text == "-" else json.loads(record_text)
        under = [op for op in record["ops"] if op["path"][:len(prefix)] == prefix]
        rest = [op for op in record["ops"] if op["path"][:len(prefix)] != prefix]
        kept = []
        unmerge(root, under, kept)
        lines += ["kept " + k for k in kept]
        record = {"ops": rest}
    elif mode == "unmerge":
        record = json.loads(record_text)
        kept = []
        unmerge(root, record["ops"], kept)
        lines += ["kept " + k for k in kept]
    else:
        raise Refusal("unknown mode %s" % mode)
    changed = (text is None and mode != "drop") or canon(root) != start
    if changed and out != "-":
        write(out, json.dumps(root, indent=2, ensure_ascii=False) + "\n", path)
    status = "changed" if changed else "same"
    if mode in ("merge", "drop"):
        status += " " + json.dumps(record, separators=(",", ":"), ensure_ascii=False)
    lines.append(status)
    return "\n".join(lines)

try:
    answer = engine(sys.argv[1:])
except Refusal as e:
    answer = "error " + re.sub(r"[\r\n]+", " ", str(e))
except Exception as e:
    answer = "error the JSON tool failed: " + re.sub(r"[\r\n]+", " ", str(e))
sys.stdout.write(answer + "\n")
