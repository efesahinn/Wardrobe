import 'package:flutter/material.dart';

import 'app.dart';
import 'features/smart_generate_v3/smart_generate_v3.dart';

void main() {
  runApp(const WardrobeApp(enableSmartGenerateV3: smartGenerateV3Available));
}
