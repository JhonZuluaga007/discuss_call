import 'package:equatable/equatable.dart';

/// res.partner record — includes FixGlass custom field isTechnicianUser.
class Partner extends Equatable {
  final int id;
  final String name;
  final String imStatus;
  final bool isTechnicianUser;

  const Partner({
    required this.id,
    required this.name,
    required this.imStatus,
    required this.isTechnicianUser,
  });

  @override
  List<Object> get props => [id, name, imStatus, isTechnicianUser];
}
