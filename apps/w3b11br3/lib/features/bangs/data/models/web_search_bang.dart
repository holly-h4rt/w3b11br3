import 'package:w3b11br3/features/bangs/data/models/bang_data.dart';
import 'package:w3b11br3/features/bangs/data/models/bang_group.dart';
import 'package:w3b11br3/features/bangs/data/models/bang_key.dart';

const webSearchBangKey = BangKey(group: BangGroup.w3b11br3, trigger: 'wl');

bool isWebSearchBang(BangData? bang) =>
    bang != null && bang.toKey() == webSearchBangKey;
