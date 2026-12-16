// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:w3b11br3/features/web_feed/data/database/database.dart' as i1;

mixin $FeedDaoMixin on i0.DatabaseAccessor<i1.FeedDatabase> {
  FeedDaoManager get managers => FeedDaoManager(this);
}

class FeedDaoManager {
  final $FeedDaoMixin _db;
  FeedDaoManager(this._db);
}
