import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'services/storage_service.dart';
import 'services/notification_service.dart';
import 'services/api_cache_service.dart';
import 'services/favourites_store.dart';
import 'services/prediction_api_service.dart';
import 'screens/predictions/predictions_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await StorageService.init();
  await ApiCacheService.sweepStaleEntries();
  // Not awaited: a slow server must not delay launch. Retries next launch.
  unawaited(FavouritesStore.importFromServerOnce(
    () => PredictionApiService.listFavourites(StorageService.getDeviceKey()),
  ));
  await MobileAds.instance.initialize();
  await NotificationService.init();
  runApp(const CosmicTransitApp());
}

class CosmicTransitApp extends StatelessWidget {
  const CosmicTransitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CosmicTransit',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: const Color(0xFF7C4DFF),
        scaffoldBackgroundColor: const Color(0xFF0D0B2E),
        fontFamily: 'SF Pro Display',
      ),
      home: const PredictionsScreen(),
    );
  }
}
