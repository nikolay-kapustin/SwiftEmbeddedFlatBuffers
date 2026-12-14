// EXPECT: cannot convert value of type 'Offset<VectorRef<UInt32>>' to expected argument type 'Offset<VectorRef<StringRef>>'
// A schema method that takes [string] rejects a vector of another kind.
import FlatBuffersCore

func addLabels<let N: Int>(
    _ builder: inout FlatBufferBuilder<N>, labels: Offset<VectorRef<StringRef>>
) throws(FlatBufferError) {
    try builder.addOffset(slot: 0, target: labels)
}

func wrongVector<let N: Int>(_ builder: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
    var words = InlineArray<2, UInt32>(repeating: 1)
    words[1] = 2
    let numbers = try builder.createVector(words.span)
    try builder.startTable(fieldCount: 1)
    try addLabels(&builder, labels: numbers)
}
