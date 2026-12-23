/* Angel Live 插件宿主引导脚本（Dart 侧在进入 index.js 之前执行）。
 *
 * 作用：在 JS 上下文里搭出 plugins 依赖的 globalThis.Host，并把「必须同步返回」
 * 的能力就地实现，把「可以异步」的能力交给 Dart。
 *
 * 为什么同步能力不能走 Dart：
 * 插件在普通函数里同步调用 Host.crypto.md5(...)、Host.session.getCookieHeader(...)、
 * Host.runtime.inflateZlib(...)。JS 上下文无法同步重入 Dart 再等结果，所以这些
 * 一律在本文件内实现，并通过 __lpSetSession / __lpSetPreloads / __lpSetCapabilities
 * 由 Dart 预先注入状态。
 *
 * 与 Dart 的协议（全部为全局函数）：
 *   __lpHostCall(id, method, argsJson)                 由 Dart 提供，接收异步调用
 *   __lpSettle(id, ok, payloadJson)                    由 Dart 调用，回填 Promise
 *   __lpSetSession(json)                               Dart 注入 {platformId: cookieHeader}
 *   __lpSetCapabilities(json)                          Dart 注入能力位
 *   __lpSetPreloads(jsonArray)                         Dart 注入已预加载脚本名
 *   __lpWsEvent(handle, eventJson)                     Dart 推送 WebSocket 事件
 *   __lpInvokePlugin(functionName, payloadJson, token) Dart 调用插件导出函数
 *   __lpEngineResolve(token, ok, payloadJson)          由 Dart 提供，接收插件返回值
 */

(function installAngelHost(global) {
  if (global.__lpBootstrapInstalled) {
    return;
  }
  global.__lpBootstrapInstalled = true;

  // ---- CommonJS 兼容 ------------------------------------------------------
  // 有的插件（如 laixiu 1.2.0）用 `module.exports = { ... }` 导出。宿主是在
  // 全局上下文直接 eval 脚本，没有 Node 的 module / exports，这里补一份同名
  // 对象；调用入口时若没设置 LiveParsePlugin，就从 module.exports 取。
  var pluginModule = { exports: {} };
  global.module = pluginModule;
  global.exports = pluginModule.exports;

  var pending = Object.create(null);
  var sequence = 0;
  var sessions = Object.create(null);
  var sessionCookieHeaders = Object.create(null);
  var capabilities = {
    loginTransaction: false,
    loginChallengeProtocol: 0,
    loginChallengePush: false,
  };
  var preloadedScripts = Object.create(null);

  function hostCall(method, args) {
    return new Promise(function (resolve, reject) {
      sequence += 1;
      var id = String(sequence);
      pending[id] = { resolve: resolve, reject: reject, method: method };
      try {
        global.__lpHostCall(id, method, JSON.stringify(args === undefined ? {} : args));
      } catch (error) {
        delete pending[id];
        reject(makeError("HOST_BRIDGE", "host bridge unavailable: " + String(error && error.message), {}));
      }
    });
  }

  // ---- 错误 ---------------------------------------------------------------

  function makeError(code, message, context) {
    var error = new Error(String(message || ""));
    error.name = "LiveParsePluginError";
    error.code = String(code || "UNKNOWN");
    error.context = context || {};
    error.isLiveParseError = true;
    return error;
  }

  function raise(code, message, context) {
    throw makeError(code, message, context);
  }

  // ---- UTF-8 / MD5 / base64 ----------------------------------------------

  function utf8Bytes(text) {
    var encoded = String(text);
    var bytes = [];
    for (var i = 0; i < encoded.length; i += 1) {
      var code = encoded.charCodeAt(i);
      if (code < 0x80) {
        bytes.push(code);
      } else if (code < 0x800) {
        bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
      } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < encoded.length) {
        var next = encoded.charCodeAt(i + 1);
        var point = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        bytes.push(0xf0 | (point >> 18), 0x80 | ((point >> 12) & 0x3f), 0x80 | ((point >> 6) & 0x3f), 0x80 | (point & 0x3f));
        i += 1;
      } else {
        bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
      }
    }
    return new Uint8Array(bytes);
  }

  var md5Shifts = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
  ];
  var md5Constants = (function () {
    var table = new Uint32Array(64);
    for (var i = 0; i < 64; i += 1) {
      table[i] = Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) >>> 0;
    }
    return table;
  })();

  function rotl(value, bits) {
    return ((value << bits) | (value >>> (32 - bits))) >>> 0;
  }

  function md5Hex(text) {
    var input = utf8Bytes(text);
    var totalLength = (((input.length + 8) >>> 6) + 1) * 64;
    var buffer = new Uint8Array(totalLength);
    buffer.set(input);
    buffer[input.length] = 0x80;
    var bitLength = input.length * 8;
    buffer[totalLength - 8] = bitLength & 0xff;
    buffer[totalLength - 7] = (bitLength >>> 8) & 0xff;
    buffer[totalLength - 6] = (bitLength >>> 16) & 0xff;
    buffer[totalLength - 5] = (bitLength >>> 24) & 0xff;

    var state = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476];
    var words = new Uint32Array(16);

    for (var offset = 0; offset < totalLength; offset += 64) {
      for (var i = 0; i < 16; i += 1) {
        var position = offset + i * 4;
        words[i] = (buffer[position] | (buffer[position + 1] << 8) | (buffer[position + 2] << 16) | (buffer[position + 3] << 24)) >>> 0;
      }
      var a = state[0];
      var b = state[1];
      var c = state[2];
      var d = state[3];
      for (var round = 0; round < 64; round += 1) {
        var f;
        var g;
        if (round < 16) {
          f = (b & c) | (~b & d);
          g = round;
        } else if (round < 32) {
          f = (d & b) | (~d & c);
          g = (5 * round + 1) % 16;
        } else if (round < 48) {
          f = b ^ c ^ d;
          g = (3 * round + 5) % 16;
        } else {
          f = c ^ (b | ~d);
          g = (7 * round) % 16;
        }
        var sum = (((a + f) >>> 0) + md5Constants[round] + words[g]) >>> 0;
        var temp = d;
        d = c;
        c = b;
        b = (b + rotl(sum, md5Shifts[round])) >>> 0;
        a = temp;
      }
      state[0] = (state[0] + a) >>> 0;
      state[1] = (state[1] + b) >>> 0;
      state[2] = (state[2] + c) >>> 0;
      state[3] = (state[3] + d) >>> 0;
    }

    var hex = "";
    for (var s = 0; s < 4; s += 1) {
      for (var byteIndex = 0; byteIndex < 4; byteIndex += 1) {
        var value = (state[s] >>> (byteIndex * 8)) & 0xff;
        hex += (value < 16 ? "0" : "") + value.toString(16);
      }
    }
    return hex;
  }

  function base64Decode(text) {
    var input = String(text || "").replace(/[\r\n\t ]/g, "");
    var alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    var output = "";
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < input.length; i += 1) {
      var char = input.charAt(i);
      if (char === "=") {
        break;
      }
      var index = alphabet.indexOf(char);
      if (index < 0) {
        continue;
      }
      buffer = (buffer << 6) | index;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        output += String.fromCharCode((buffer >> bits) & 0xff);
      }
    }
    return output;
  }

  // ---- 压缩：优先用插件预加载的 fflate ------------------------------------

  function toBytes(value) {
    if (value instanceof Uint8Array) {
      return value;
    }
    if (Array.isArray(value)) {
      return new Uint8Array(value);
    }
    if (value && typeof value.length === "number") {
      return new Uint8Array(value);
    }
    return new Uint8Array(0);
  }

  function inflateZlib(bytes) {
    if (global.fflate && typeof global.fflate.inflateSync === "function") {
      return global.fflate.inflateSync(toBytes(bytes));
    }
    raise("UNSUPPORTED", "Host.runtime.inflateZlib 需要插件预加载 fflate", {});
  }

  function inflateGzip(bytes) {
    if (global.fflate && typeof global.fflate.gunzipSync === "function") {
      return global.fflate.gunzipSync(toBytes(bytes));
    }
    raise("UNSUPPORTED", "Host.runtime.inflateGzip 需要插件预加载 fflate", {});
  }

  // ---- WebSocket -----------------------------------------------------------

  function openWebSocket(options) {
    return hostCall("ws.open", options || {}).then(function (result) {
      var handle = String((result && result.handle) || "");
      if (!handle) {
        throw makeError("WS_OPEN_FAILED", "host did not return a ws handle", {});
      }
      var listeners = [];
      var backlog = [];
      var closed = false;

      sessions[handle] = {
        deliver: function (event) {
          if (closed) {
            return;
          }
          if (listeners.length === 0) {
            backlog.push(event);
            return;
          }
          for (var i = 0; i < listeners.length; i += 1) {
            listeners[i](event);
          }
        },
      };

      return {
        handle: handle,
        send: function (payload) {
          var frame = payload || {};
          return hostCall("ws.send", {
            handle: handle,
            type: String(frame.type || "text"),
            text: frame.text,
            bytesBase64: frame.bytesBase64,
          });
        },
        close: function (payload) {
          closed = true;
          delete sessions[handle];
          return hostCall("ws.close", {
            handle: handle,
            code: payload && payload.code,
            reason: payload && payload.reason,
          });
        },
        onMessage: function (callback) {
          if (typeof callback !== "function") {
            return;
          }
          listeners.push(callback);
          while (backlog.length > 0 && closed === false) {
            callback(backlog.shift());
          }
        },
      };
    });
  }

  global.__lpWsEvent = function (handle, eventJson) {
    var session = sessions[String(handle)];
    if (!session) {
      return;
    }
    var event;
    try {
      event = JSON.parse(eventJson || "{}");
    } catch (error) {
      event = { type: "error", message: "invalid event payload" };
    }
    if (event.type === "closed" || event.type === "error") {
      delete sessions[String(handle)];
    }
    session.deliver(event);
  };

  // ---- 注入点 --------------------------------------------------------------

  global.__lpSettle = function (id, ok, payloadJson) {
    var entry = pending[String(id)];
    if (!entry) {
      return;
    }
    delete pending[String(id)];
    var payload;
    try {
      payload = JSON.parse(payloadJson || "null");
    } catch (error) {
      payload = null;
    }
    if (ok) {
      entry.resolve(payload);
      return;
    }
    var error = payload && typeof payload === "object" ? payload : {};
    entry.reject(makeError(error.code || "HOST_ERROR", error.message || "host call failed", error.context || {}));
  };

  global.__lpSetSession = function (json) {
    var source = {};
    try {
      source = JSON.parse(json || "{}");
    } catch (error) {
      source = {};
    }
    sessionCookieHeaders = Object.create(null);
    Object.keys(source).forEach(function (key) {
      sessionCookieHeaders[String(key)] = String(source[key] == null ? "" : source[key]);
    });
  };

  global.__lpSetCapabilities = function (json) {
    var source;
    try {
      source = JSON.parse(json || "{}");
    } catch (error) {
      source = {};
    }
    // 必须原地改字段：插件可能已经持有 Host.capabilities 的引用。
    capabilities.loginTransaction = source.loginTransaction === true;
    capabilities.loginChallengeProtocol = Number(source.loginChallengeProtocol) || 0;
    capabilities.loginChallengePush = source.loginChallengePush === true;
  };

  global.__lpSetPreloads = function (jsonArrayText) {
    preloadedScripts = Object.create(null);
    try {
      var names = JSON.parse(jsonArrayText || "[]");
      for (var i = 0; i < names.length; i += 1) {
        preloadedScripts[String(names[i])] = true;
      }
    } catch (error) {
      preloadedScripts = Object.create(null);
    }
  };

  function resolvePluginExport() {
    var plugin = global.LiveParsePlugin;
    if (plugin && typeof plugin === "object") {
      return plugin;
    }
    var exported = global.module && global.module.exports;
    if (exported && typeof exported === "object") {
      return exported;
    }
    return null;
  }

  global.__lpInvokePlugin = function (functionName, payloadJson, token) {
    var plugin = resolvePluginExport();
    if (!plugin || typeof plugin[functionName] !== "function") {
      global.__lpEngineResolve(token, false, JSON.stringify({
        code: "UNSUPPORTED",
        message: "plugin does not implement " + String(functionName),
        context: {},
      }));
      return;
    }
    var payload;
    try {
      payload = JSON.parse(payloadJson || "{}");
    } catch (error) {
      payload = {};
    }
    Promise.resolve()
      .then(function () {
        return plugin[functionName](payload);
      })
      .then(function (value) {
        var text;
        try {
          text = JSON.stringify(value === undefined ? null : value);
        } catch (error) {
          text = "null";
        }
        global.__lpEngineResolve(token, true, text);
      })
      .catch(function (error) {
        global.__lpEngineResolve(token, false, JSON.stringify({
          code: String((error && error.code) || "PLUGIN_ERROR"),
          message: String((error && error.message) || error || ""),
          context: (error && error.context) || {},
        }));
      });
  };

  // ---- Host ----------------------------------------------------------------

  global.Host = {
    http: {
      request: function (options) {
        return hostCall("http.request", options || {});
      },
    },
    crypto: {
      md5: function (input) {
        return md5Hex(String(input === undefined || input === null ? "" : input));
      },
      base64Decode: base64Decode,
    },
    session: {
      getCookieHeader: function (platformId) {
        var key = String(platformId || "");
        var value = sessionCookieHeaders[key];
        return typeof value === "string" ? value : "";
      },
      seedTransactionCookies: function (transactionId, cookies, options) {
        return hostCall("session.seedTransactionCookies", {
          transactionId: String(transactionId || ""),
          cookies: cookies && typeof cookies === "object" ? cookies : {},
          options: options && typeof options === "object" ? options : {}
        });
      },
    },
    time: {
      nowMillis: function () {
        return Date.now();
      },
    },
    capabilities: capabilities,
    runtime: {
      loadBuiltinScript: function (name) {
        var key = String(name || "");
        if (preloadedScripts[key]) {
          return true;
        }
        raise("UNSUPPORTED", "宿主未预加载脚本 " + key, {});
      },
      inflateZlib: inflateZlib,
      inflateGzip: inflateGzip,
      decompressGzip: inflateGzip,
    },
    ws: {
      open: openWebSocket,
    },
    makeError: makeError,
    raise: raise,
    log: function () {
      var args = Array.prototype.slice.call(arguments);
      hostCall("log", { message: args.map(function (item) { return typeof item === "string" ? item : JSON.stringify(item); }).join(" ") }).catch(function () {});
    },
  };

  if (typeof console === "undefined") {
    global.console = {
      log: function () {
        global.Host.log.apply(null, arguments);
      },
      warn: function () {},
      error: function () {
        global.Host.log.apply(null, arguments);
      },
    };
  }
})(globalThis);
