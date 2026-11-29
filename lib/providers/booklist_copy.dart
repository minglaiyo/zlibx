// Booklist copy helper (split out of booklists_controller.dart):
// the four identical full-field rebuilds in the controller
// (_withColor / _withPrivate / _withFavorite and the count bump in
// noteBookAdded) are one function now, so a field added to Booklist
// can no longer be silently dropped by one call site.
import 'package:olib_api_plugin/olib_api_plugin.dart';

/// Sentinel default for [copyBooklist]'s color: "leave the color alone".
/// It is distinct from passing `color: null`, which clears the color —
/// a rollback must be able to restore a snapshot that carried no color.
const Object _keepColor = Object();

/// Rebuild [list] with new values for the given fields, copying every
/// other field verbatim (all 15 constructor fields, same values as the
/// originals). Omit a field to keep it; pass `color: null` to clear
/// the color.
Booklist copyBooklist(
  Booklist list, {
  Object? color = _keepColor,
  bool? isPrivate,
  bool? isFavorite,
  int? count,
}) => Booklist(
  id: list.id,
  name: list.name,
  description: list.description,
  author: list.author,
  authorProfile: list.authorProfile,
  authorAvatar: list.authorAvatar,
  count: count ?? list.count,
  views: list.views,
  comments: list.comments,
  color: identical(color, _keepColor) ? list.color : color as int?,
  isPrivate: isPrivate ?? list.isPrivate,
  isFavorite: isFavorite ?? list.isFavorite,
  coverUrl: list.coverUrl,
  url: list.url,
  previewBooks: list.previewBooks,
);
