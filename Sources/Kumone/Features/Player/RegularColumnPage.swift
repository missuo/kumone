/// What the regular now-playing page's right column shows: the lyrics, or
/// the song's comments (switched by `RegularColumnSwitch`).
enum RegularColumnPage: Hashable {
    case lyrics, comments
}
