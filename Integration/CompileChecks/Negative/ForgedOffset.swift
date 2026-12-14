// EXPECT: is inaccessible due to 'internal' protection level
// An offset cannot be made from a number: only the builder creates one.
import FlatBuffersCore

enum Kind {}

func forge() -> Offset<Kind> {
    Offset<Kind>(distance: 8)
}
