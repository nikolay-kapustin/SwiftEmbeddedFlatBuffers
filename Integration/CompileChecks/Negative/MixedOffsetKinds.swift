// EXPECT: cannot convert value of type 'Offset<ReadingKind>' to expected argument type 'Offset<SensorKind>'
// A schema method accepts only the offset of its own table kind.
import FlatBuffersCore

enum SensorKind {}
enum ReadingKind {}

func finishSensor<let N: Int>(
    _ builder: inout FlatBufferBuilder<N>, root: Offset<SensorKind>
) throws(FlatBufferError) {
    try builder.finish(root: root)
}

func wrongRoot<let N: Int>(_ builder: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
    try builder.startTable(fieldCount: 0)
    let reading = try builder.endTable(as: ReadingKind.self)
    try finishSensor(&builder, root: reading)
}
