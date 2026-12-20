// Run only the bundled template. The existing extension is compiled for syntax,
// never executed by the installer. No filesystem or network bridge is exposed.
import Foundation
import JavaScriptCore

let input = try JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as! [String: String]
let js = JSContext()!
js.exceptionHandler = { _, _ in
    FileHandle.standardError.write(Data("Check the Clash extension syntax, port and subscription structure.\n".utf8))
    exit(1)
}
js.setObject(input["script"]!, forKeyedSubscript: "source" as NSString)
js.setObject(input["config"]!, forKeyedSubscript: "runtime" as NSString)
js.evaluateScript("new Function(source)")
js.evaluateScript(input["template"]!)
guard let json = js.evaluateScript("JSON.stringify(main(JSON.parse(runtime)))")?.toString() else { exit(1) }
print(json)
