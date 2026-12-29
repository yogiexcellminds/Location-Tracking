/// A trip name or photo that the server does not have yet. Names match Extras.kt and Extras.swift.
enum ExtraKind {
  tripName('TRIP_NAME'),
  tripPhoto('TRIP_PHOTO'),
  photoDelete('PHOTO_DELETE'),
  profilePhoto('PROFILE_PHOTO'),
  profileRemove('PROFILE_REMOVE');

  const ExtraKind(this.code);
  final String code;
}

class Extra {
  const Extra(this.kind, this.id, {this.tripId, this.name, this.error, this.progress});

  factory Extra.fromMap(Map<Object?, Object?> map) => Extra(
    ExtraKind.values.firstWhere((kind) => kind.code == map['kind']),
    map['id']! as String,
    tripId: map['tripId'] as String?,
    name: map['name'] as String?,
    error: map['error'] as String?,
    progress: (map['progress'] as num?)?.toDouble(),
  );

  final ExtraKind kind;

  /// The photo's, or the trip's for a name.
  final String id;
  final String? tripId;
  final String? name;

  /// Why the server refused it. It is not sent again until the engineer asks for that.
  final String? error;

  /// From 0 to 1 while it is being sent.
  final double? progress;
}
