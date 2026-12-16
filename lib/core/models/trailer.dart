/// One playable video for a game.
class Trailer {
  final String url;
  final String? title;
  final String? thumbnail;

  const Trailer({required this.url, this.title, this.thumbnail});

  Map<String, dynamic> toJson() => {
        'url': url,
        if (title != null) 'title': title,
        if (thumbnail != null) 'thumbnail': thumbnail,
      };

  factory Trailer.fromJson(Map<String, dynamic> json) => Trailer(
        url: json['url'] as String,
        title: json['title'] as String?,
        thumbnail: json['thumbnail'] as String?,
      );

  @override
  bool operator ==(Object other) => other is Trailer && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
