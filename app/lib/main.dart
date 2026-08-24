import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router.dart';
import 'core/theme.dart';

void main() => runApp(const ProviderScope(child: PayRozgarApp()));

class PayRozgarApp extends ConsumerWidget {
  const PayRozgarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: 'PayRozgar',
    theme: payRozgarTheme,
    routerConfig: ref.watch(routerProvider),
  );
}
