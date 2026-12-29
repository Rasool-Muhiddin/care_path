import '../data/chat_message_model.dart';

/// Merging what the server sends into the messages of an open chat (case chats
/// and the discussion room). Both return the same list when nothing changes,
/// so that a poll without news does not rebuild the screen.

/// [existing] with the newer version of each edited message, in its place.
/// Messages that are not loaded are ignored: adding one would leave a gap
/// before it that "load earlier" never fills.
List<T> replaceEdited<T extends EditableMessage>(List<T> existing, Iterable<T> incoming) {
  final edited = {
    for (final m in incoming)
      if (m.editedAt != null) m.id: m,
  };
  if (edited.isEmpty) return existing;
  var changed = false;
  final result = existing.map((old) {
    final m = edited[old.id];
    if (m == null || !(old.editedAt?.isBefore(m.editedAt!) ?? true)) return old;
    changed = true;
    return m;
  }).toList();
  return changed ? result : existing;
}

/// [existing] and the [incoming] messages it does not have yet (one we sent
/// ourselves also arrives with the next poll), in the order the server saved
/// them.
List<T> addNew<T extends EditableMessage>(List<T> existing, Iterable<T> incoming) {
  final known = existing.map((m) => m.id).toSet();
  final fresh = incoming.where((m) => !known.contains(m.id)).toList();
  if (fresh.isEmpty) return existing;
  return [...existing, ...fresh]..sort((a, b) => a.id.compareTo(b.id));
}

/// A response to a load: the first page ([afterId] null), or a poll, which has
/// the messages after [afterId] and the older ones edited lately.
List<T> mergeLoaded<T extends EditableMessage>(List<T> existing, List<T> incoming, {int? afterId}) =>
    addNew(replaceEdited(existing, incoming), incoming.where((m) => afterId == null || m.id > afterId));
