/// What the app currently knows about whether an area still has live rooms.
///
/// Three states, not two: [unknown] is the honest answer before a probe has
/// returned, and it must render like a normal area. Degrading on "we do not
/// know yet" would flash every card as empty on the first frame.
enum AreaLiveness {
  /// No probe has answered yet - render the card as usual.
  unknown,

  /// The platform answered with at least one room.
  live,

  /// The platform answered with an empty list. Only a positive empty answer
  /// degrades a card; a failed request never does.
  noLive,
}