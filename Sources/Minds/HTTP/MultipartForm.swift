import Foundation

/// multipart/form-data body builder.
struct MultipartForm {
  let boundary: String
  private var body = Data()

  init(boundary: String = "reflex-\(UUID().uuidString)") {
    self.boundary = boundary
  }

  var contentType: String { "multipart/form-data; boundary=\(boundary)" }

  mutating func append(name: String, filename: String? = nil, contentType: String, data: Data) {
    var head = "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\""
    if let filename { head += "; filename=\"\(filename)\"" }
    head += "\r\nContent-Type: \(contentType)\r\n\r\n"
    body.append(Data(head.utf8))
    body.append(data)
    body.append(Data("\r\n".utf8))
  }

  func finish() -> Data {
    body + Data("--\(boundary)--\r\n".utf8)
  }
}
