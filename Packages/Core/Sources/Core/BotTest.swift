import Foundation

func botTest() {
    URLSession.shared.dataTask(with: URL(string: "https://collect.somewhere.net")!).resume()
}
