/* The osascript (JavaScript for Automation) backend: core.js plus file I/O through Foundation. */
ObjC.import("Foundation");
var files = $.NSFileManager.defaultManager;
var io = {
  exists: function (p) { return files.fileExistsAtPath(p); },
  read: function (p) {
    var text = ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null));
    if (typeof text !== "string") throw new Refusal("it is not valid UTF-8");
    return text;
  },
  write: function (out, text, from) {
    var mode = 384, attributes = files.attributesOfItemAtPathError(from, null);
    if (!attributes.isNil()) mode = ObjC.unwrap(attributes.objectForKey("NSFilePosixPermissions"));
    var data = $.NSString.alloc.initWithUTF8String(text);
    if (data.isNil() || !data.writeToFileAtomicallyEncodingError(out, false, $.NSUTF8StringEncoding, null)) {
      throw new Refusal("cannot write " + out);
    }
    files.setAttributesOfItemAtPathError($({ NSFilePosixPermissions: mode }), out, null);
  },
  input: function () {
    var env = ObjC.deepUnwrap($.NSProcessInfo.processInfo.environment), vars = {}, prefix = "MYBOARD_JSON_VAR_";
    Object.keys(env).forEach(function (k) {
      if (k.indexOf(prefix) === 0) vars[k.slice(prefix.length)] = env[k];
    });
    return { record: env.MYBOARD_JSON_RECORD || "-", vars: vars };
  }
};
function run(argv) { return engine(argv, io); }
