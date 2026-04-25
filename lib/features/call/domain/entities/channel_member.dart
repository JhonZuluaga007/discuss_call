import 'package:equatable/equatable.dart';

/// Ref to a persona (partner or guest) — {"id": 313666, "type": "partner"}
class PersonaRef extends Equatable {
  final int id;
  final String type; // "partner" | "guest"

  const PersonaRef({required this.id, required this.type});

  @override
  List<Object> get props => [id, type];
}

/// Ref to a thread/channel — {"id": 8747, "model": "discuss.channel"}
class ThreadRef extends Equatable {
  final int id;
  final String model;

  const ThreadRef({required this.id, required this.model});

  @override
  List<Object> get props => [id, model];
}

/// discuss.channel.member record.
/// Real response uses "thread" (not "channel") and "persona" as {id, type}.
class ChannelMember extends Equatable {
  final int id;
  final PersonaRef persona;
  final ThreadRef thread;

  const ChannelMember({
    required this.id,
    required this.persona,
    required this.thread,
  });

  @override
  List<Object> get props => [id, persona, thread];
}
