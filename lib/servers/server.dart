import '../core/models.dart';
import 'api.dart';
import 'desk.dart';

/// Where a cover is, and what to send along to get it.
class CoverSource {
  const CoverSource(this.key, this.url, [this.headers]);

  /// Changes when the picture does.
  final String key;
  final String url;
  final Future<Map<String, String>> Function()? headers;

  @override
  bool operator ==(Object other) => other is CoverSource && other.key == key;
  @override
  int get hashCode => key.hashCode;
}

/// What the player reports back while it plays.
abstract interface class Listening {
  Recording get recording;

  /// Where the server says to start, if it knows better than this device.
  Place? get place;

  /// Saves the place.
  Future<void> report(double seconds);
  Future<void> end(double seconds);
}

/// A server with books on it.
abstract class BookServer {
  BookServer(this.account);
  Account account;

  Api get api;

  /// What someone may change about the books themselves.
  Desk get desk;

  /// Whether the server keeps what someone says about a book: any status, a
  /// rating and a note. Others only know finished, and put aside.
  bool get keepsOpinions;

  Future<List<ServerLibrary>> libraries();

  /// Every book of the libraries that are not hidden, with the places the
  /// server knows. [onSome] is called as they come in.
  Future<Catalog> books({void Function(Catalog)? onSome});

  Future<Listening> listen(Book book);

  /// The newest place, or null when the server has none.
  Future<Place?> place(Book book);
  Future<void> savePlace(Book book, Place place);
  Future<void> setStatus(Book book, ReadStatus status);
  Future<void> rate(Book book, double rating);
  Future<void> saveNote(Book book, String note);

  /// Forgets how far someone read or listened, or both.
  Future<void> forget(Book book, {required bool text, required bool audio});

  CoverSource? cover(Book book, {bool large = false});

  /// Where the file to read is.
  Future<(Uri, Map<String, String>)> readable(Book book);

  Future<List<Mark>> marks(Book book);

  /// The highlights in all books, or null when the server has none.
  Future<List<Mark>?> highlights();

  /// Saves a mark and returns the server's name for it, or null when the
  /// server has no place for this kind.
  Future<String?> addMark(Book book, Mark mark);
  Future<void> updateMark(Book book, Mark mark);
  Future<void> removeMark(Book book, Mark mark);

  Future<List<Shelf>> shelves();
  Future<Shelf> addShelf(
    String name,
    List<Book> books, {
    ShelfKind kind = ShelfKind.collection,
  });
  Future<void> putOnShelf(Shelf shelf, Book book, bool on);
  Future<void> renameShelf(Shelf shelf, String name);
  Future<void> removeShelf(Shelf shelf);
}

class Catalog {
  const Catalog(this.books, this.places, [this.opinions = const {}]);
  final List<Book> books;
  final Map<String, Place> places;
  final Map<String, Opinion> opinions;
}

/// [work] for each of [items], a few at a time.
Future<void> aFew<T>(
  Iterable<T> items,
  Future<void> Function(T) work, [
  int atOnce = 4,
]) async {
  final rest = items.iterator;
  Future<void> lane() async {
    while (rest.moveNext()) {
      await work(rest.current);
    }
  }

  await Future.wait([for (var i = 0; i < atOnce; i++) lane()]);
}
