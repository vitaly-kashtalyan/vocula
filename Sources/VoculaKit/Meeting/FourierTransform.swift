import Foundation

struct FourierTransform: Sendable {
  let size: Int
  private let cosines: [Float]
  private let sines: [Float]
  private let swaps: [(Int, Int)]

  init(size: Int) {
    precondition(size > 1 && size & (size - 1) == 0)
    self.size = size
    cosines = (0..<size / 2).map { cos(2 * Float.pi * Float($0) / Float(size)) }
    sines = (0..<size / 2).map { sin(2 * Float.pi * Float($0) / Float(size)) }
    let bits = size.trailingZeroBitCount
    swaps = (0..<size).compactMap { index in
      var reversed = 0
      var rest = index
      for _ in 0..<bits {
        reversed = reversed << 1 | rest & 1
        rest >>= 1
      }
      return reversed > index ? (index, reversed) : nil
    }
  }

  func forward(_ real: inout [Float], _ imaginary: inout [Float]) {
    transform(&real, &imaginary, sign: -1)
  }

  func inverse(_ real: inout [Float], _ imaginary: inout [Float]) {
    transform(&real, &imaginary, sign: 1)
    let scale = 1 / Float(size)
    for index in 0..<size {
      real[index] *= scale
      imaginary[index] *= scale
    }
  }

  private func transform(_ real: inout [Float], _ imaginary: inout [Float], sign: Float) {
    for (a, b) in swaps {
      real.swapAt(a, b)
      imaginary.swapAt(a, b)
    }
    var length = 2
    while length <= size {
      let half = length / 2
      let step = size / length
      for start in stride(from: 0, to: size, by: length) {
        for offset in 0..<half {
          let turnReal = cosines[offset * step]
          let turnImaginary = sign * sines[offset * step]
          let a = start + offset
          let b = a + half
          let productReal = real[b] * turnReal - imaginary[b] * turnImaginary
          let productImaginary = real[b] * turnImaginary + imaginary[b] * turnReal
          real[b] = real[a] - productReal
          imaginary[b] = imaginary[a] - productImaginary
          real[a] += productReal
          imaginary[a] += productImaginary
        }
      }
      length <<= 1
    }
  }
}
