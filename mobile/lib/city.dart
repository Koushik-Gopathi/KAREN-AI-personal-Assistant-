/// Where the user is, as far as Karen knows: what they said, or a guess from the internet address of the phone.
class City {
  final String name;
  final double? lat, lon; // null until they were looked up for a city the user said
  final bool said; // the user said it, so no guess replaces it
  final DateTime at;
  const City(this.name, {this.lat, this.lon, this.said = false, required this.at});

  City.fromJson(Map json)
      : this(json['name'] as String,
            lat: (json['lat'] as num?)?.toDouble(),
            lon: (json['lon'] as num?)?.toDouble(),
            said: json['said'] == true,
            at: DateTime.parse(json['at'] as String));

  Map<String, dynamic> toJson() =>
      {'name': name, if (lat != null) 'lat': lat, if (lon != null) 'lon': lon, if (said) 'said': true, 'at': at.toIso8601String()};

  /// As the Brain reads it with a question.
  @override
  String toString() => said ? name : '$name (a guess)';
}
