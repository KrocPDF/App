import 'package:flutter_riverpod/legacy.dart';

enum AppMode { confidential, nonConfidential }

final appModeProvider = StateProvider<AppMode>((ref) => AppMode.confidential);
