// Futtatás: swiftc Sources/Links.swift Tests/main.swift -o /tmp/links_check && /tmp/links_check
import Foundation

func u(_ s: String) -> URL { URL(string: s)! }

assert(Links.isInApp(u("https://chat.google.com/room/x")))
assert(Links.isInApp(u("https://accounts.google.com/signin")))
assert(Links.isInApp(u("https://lh3.googleusercontent.com/a.png")))
assert(Links.isInApp(u("https://login.microsoftonline.com/common")))
assert(Links.isInApp(u("https://acme.okta.com/app")))
assert(!Links.isInApp(u("https://evilgoogle.com/")))
assert(!Links.isInApp(u("https://google.com.evil.net/")))
assert(!Links.isInApp(u("https://github.com/")))
assert(!Links.isInApp(u("https://docs.google.com/document/d/x")))
assert(!Links.isInApp(u("https://meet.google.com/abc")))
assert(Links.redirectTarget(u("https://www.google.com/url?q=https://github.com/a%3Fb%3D1&sa=D")) == u("https://github.com/a?b=1"))
assert(Links.redirectTarget(u("https://www.google.com/url?q=javascript:alert(1)")) == nil)
assert(Links.redirectTarget(u("https://evil.com/url?q=https://x.com")) == nil)
assert(Links.redirectTarget(u("https://chat.google.com/room")) == nil)
print("Links: OK")
