// Dumps the Xray config the app would generate for one node.
//
// Development-only: it is not bundled with the app. Usage:
//   dart run tool/xray_config_dump.dart <profile.json> <nodeTag> <out.json> [socksPort]
import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/xray/xray_config.dart';

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln('usage: dart run tool/xray_config_dump.dart <profile> <tag> <out> [port]');
    exitCode = 64;
    return;
  }
  final profile = await File(args[0]).readAsString();
  final port = args.length > 3 ? int.parse(args[3]) : 10808;
  final config = XrayConfig.build(
    profile,
    nodeTag: args[1],
    socksPort: port,
    httpPort: port + 1,
  );
  if (config == null) {
    stderr.writeln('node ${args[1]} is not supported by Xray');
    exitCode = 2;
    return;
  }
  await File(args[2]).writeAsString(const JsonEncoder.withIndent('  ').convert(config));
  stdout.writeln('wrote ${args[2]}');
}
