import 'package:equatable/equatable.dart';

/// A series a work belongs to, and the work's position in it
class BookSeries extends Equatable {
  /// Open Library series ID, e.g. "OL357664L"
  final String key;
  final String name;

  /// Position as given by Open Library (usually a number, e.g. "28");
  /// null if unknown
  final String? position;

  const BookSeries({required this.key, required this.name, this.position});

  /// "Book 28 in Miss Silver", or "Part of Miss Silver" without a position
  String get label =>
      position != null ? 'Book $position in $name' : 'Part of $name';

  @override
  List<Object?> get props => [key, name, position];
}
