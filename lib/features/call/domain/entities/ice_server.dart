import 'package:equatable/equatable.dart';

class IceServer extends Equatable {
  final dynamic urls; // String or List<String>
  final String? username;
  final String? credential;

  const IceServer({required this.urls, this.username, this.credential});

  Map<String, dynamic> toMap() => {
        'urls': urls,
        if (username != null) 'username': username,
        if (credential != null) 'credential': credential,
      };

  @override
  List<Object?> get props => [urls, username, credential];
}
