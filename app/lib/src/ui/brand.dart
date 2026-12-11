import 'package:flutter/material.dart';

/// Official DOOM VPN wordmark, always rendered left-to-right.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, this.height = 26});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: 'DOOM VPN',
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Image.asset(
          'assets/brand/doom_vpn_logo.png',
          height: height,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
      ),
    );
  }
}

/// Square DOOM mark used on the splash screen and in the drawer.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 54});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.22);
    return Semantics(
      image: true,
      label: 'DOOM VPN',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: size * 0.18,
              offset: Offset(0, size * 0.05),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Image.asset(
            'assets/brand/doom_vpn_icon.png',
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.high,
          ),
        ),
      ),
    );
  }
}
