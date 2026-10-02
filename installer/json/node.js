/* The node backend: core.js plus file I/O. */
var fs = require("fs");
var io = {
  exists: function (p) { return fs.existsSync(p); },
  read: function (p) {
    var bytes = fs.readFileSync(p), text = bytes.toString("utf8");
    if (Buffer.compare(Buffer.from(text, "utf8"), bytes) !== 0) throw new Refusal("it is not valid UTF-8");
    return text;
  },
  write: function (out, text, from) {
    var mode = 384;
    try { mode = fs.statSync(from).mode & 4095; } catch (e) { /* a new file: 0600 */ }
    fs.writeFileSync(out, text, { mode: mode });
    fs.chmodSync(out, mode);
  },
  input: function () {
    var vars = {}, prefix = "MYBOARD_JSON_VAR_";
    Object.keys(process.env).forEach(function (k) {
      if (k.indexOf(prefix) === 0) vars[k.slice(prefix.length)] = process.env[k];
    });
    return { record: process.env.MYBOARD_JSON_RECORD || "-", vars: vars };
  }
};
process.stdout.write(engine(process.argv.slice(1), io) + "\n");
