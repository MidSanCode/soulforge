/// QuickJS 沙箱的门面：按平台选择实现。
///
/// - 桌面 / 移动（有 `dart:io`）：`quickjs_sandbox_io.dart`，真实 QuickJS
/// - Web：`quickjs_sandbox_web.dart`，空实现（无原生库可用）
///
/// 用条件导入而非运行时判断，是为了让 `dart:ffi` 完全不出现在 Web 编译图中。
library;

export 'quickjs_sandbox_io.dart'
    if (dart.library.js_interop) 'quickjs_sandbox_web.dart'
    show
        QuickJsSandbox,
        QuickJsRuntimeHandle,
        ScriptResult,
        PendingHostCall,
        CallUnwrap,
        unwrapCallResult;

// 日志类型与平台无关，统一从这里导出，上层只 import 这一个文件。
export 'plugin_log.dart';
