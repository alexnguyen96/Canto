import '../core/models.dart';
import 'api.dart';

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

  /// Saves the place. [listened] is the seconds heard since the last call.
  Future<void> report(double seconds, double listened);
  Future<void> end(double seconds, double listened);
}

/// A server with books on it.
abstract class BookServer {
  BookServer(this.account);
  Account account;

  Api get api;

  Future<List<ServerLibrary>> libraries();

  /// Every book of the libraries that are not hidden, with the places the
  /// server knows. [onSome] is called as they come in.
  Future<Catalog> books({void Function(Catalog)? onSome});

  Future<Listening> listen(Book book);

  /// The newest place, or null when the server has none.
  Future<Place?> place(Book book);
  Future<void> savePlace(Book book, Place place);
  Future<void> setFinished(Book book, bool finished);

  CoverSource? cover(Book book, {bool large = false});

  /// Where the file to read is.
  Future<(Uri, Map<String, String>)> readable(Book book);

  Future<List<Mark>> marks(Book book);

  /// Saves a mark and returns the server's name for it, or null when the
  /// server has no place for this kind.
  Future<String?> addMark(Book book, Mark mark);
  Future<void> updateMark(Book book, Mark mark);
  Future<void> removeMark(Book book, Mark mark);

  Future<List<Shelf>> shelves();
  Future<Shelf> addShelf(String name, List<Book> books);
  Future<void> putOnShelf(Shelf shelf, Book book, bool on);

  /// Time spent reading, for the server's statistics.
  Future<void> logReading(Book book, DateTime from, Duration spent, Place at);
}

class Catalog {
  const Catalog(this.books, this.places);
  final List<Book> books;
  final Map<String, Place> places;
}
