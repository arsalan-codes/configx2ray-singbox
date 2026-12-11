import 'package:arsalan_confs/src/calibration.dart';
import 'package:arsalan_confs/src/models/server_info.dart';
import 'package:flutter_test/flutter_test.dart';

ServerInfo _server(String tag) {
  final parts = tag.split('-');
  return ServerInfo(
    tag: tag,
    countryCode: parts.first,
    number: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    isEndpoint: false,
  );
}

void main() {
  final servers = [
    _server('US-01'),
    _server('US-02'),
    _server('DE-03'),
    _server('DE-01'),
    _server('JP-05'),
  ];

  test('known delays come first, fastest first', () {
    final order = calibrationOrder(
      servers: servers,
      delays: {'US-01': 300, 'DE-03': 90, 'JP-05': 450},
      limit: 3,
    );

    expect(order, ['DE-03', 'US-01', 'JP-05']);
  });

  test('unmeasured nodes follow instead of being dropped', () {
    final order = calibrationOrder(
      servers: servers,
      delays: {'DE-03': 90},
      limit: 4,
    );

    expect(order, ['DE-03', 'DE-01', 'JP-05', 'US-01']);
    expect(order.contains('US-02'), isFalse, reason: 'limit caps the list');
  });

  test('the active node and quarantined nodes are not retried', () {
    final order = calibrationOrder(
      servers: servers,
      delays: {'DE-03': 90, 'US-01': 120, 'DE-01': 60},
      quarantined: {'US-01'},
      activeTag: 'DE-03',
      limit: 5,
    );

    expect(order, isNot(contains('DE-03')));
    expect(order, isNot(contains('US-01')));
    expect(order.first, 'DE-01');
  });

  test('a node with a delay of zero counts as unmeasured', () {
    final order = calibrationOrder(
      servers: [_server('US-01'), _server('US-02')],
      delays: {'US-01': 0, 'US-02': 55},
      limit: 2,
    );

    expect(order, ['US-02', 'US-01']);
  });

  test('an empty limit yields nothing', () {
    expect(
      calibrationOrder(servers: servers, delays: const {}, limit: 0),
      isEmpty,
    );
  });
}
