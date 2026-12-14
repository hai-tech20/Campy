// Web-only helpers behind the "install the app" prompt.
//
// The stub keeps non-web builds compiling; the web implementation talks to the
// browser through `package:web`. Consumers import this file directly and do
// not need to know which platform they are on.
export 'app_install_stub.dart'
    if (dart.library.js_interop) 'app_install_web.dart';
