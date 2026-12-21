import 'package:flutter/foundation.dart';

/// Whether a secondary page currently covers the home shell.
///
/// The app router owns the route stack and writes this flag in
/// `LiveRouteObserver`; features such as the mobile home shell only read it,
/// so they never have to import the router layer.
class HomeRouteCoverage {
  HomeRouteCoverage._();

  static final ValueNotifier<bool> covered = ValueNotifier<bool>(false);
}
