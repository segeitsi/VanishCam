import AppKit
@main struct Check {
 static func main(){
   _=NSApplication.shared
   do {try checkRenderer()}catch{print(error.localizedDescription);exit(1)}
 }
}
