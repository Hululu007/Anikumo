// Batch 300 (#21): shared queue-ordering logic for the
// download queues (anime/film share DownloadManager,
// manga has its own queue). Pure list operations so the
// ordering rules are unit-testable without a downloader.

/// ReorderableListView.onReorderItem semantics:
/// [newIndex] is already adjusted for the removed item.
void reorderQueueInPlace<T>(List<T> list, int oldIndex, int newIndex) {
  if (oldIndex < 0 || oldIndex >= list.length) return;
  var target = newIndex;
  if (target < 0) target = 0;
  if (target >= list.length) target = list.length - 1;
  if (target == oldIndex) return;
  final item = list.removeAt(oldIndex);
  list.insert(target, item);
}

/// Move [item] to the front; false when it is not queued.
bool moveQueueItemToFront<T>(List<T> list, T item) {
  final index = list.indexOf(item);
  if (index < 0) return false;
  if (index == 0) return true;
  list.removeAt(index);
  list.insert(0, item);
  return true;
}
