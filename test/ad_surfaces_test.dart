import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:campy/services/ads_service.dart';
import 'package:campy/services/vendor_service.dart';
import 'package:campy/widgets/ad_surfaces.dart';

void main() {
  const ads = [
    ActiveAd(
      campaignId: 'campaign-a',
      vendorId: 'vendor-a',
      shopName: 'Shop A',
      shopVerified: false,
      title: 'Product A',
      body: '',
      priority: 1,
    ),
    ActiveAd(
      campaignId: 'campaign-b',
      vendorId: 'vendor-b',
      shopName: 'Shop B',
      shopVerified: false,
      title: 'Product B',
      body: '',
      priority: 1,
    ),
  ];

  test('popup selection differs from the last app launch', () async {
    SharedPreferences.setMockInitialValues({});

    final first = await chooseNextPopupAdForUser(ads, userId: 'member-a');
    final nextLaunch = await chooseNextPopupAdForUser(ads, userId: 'member-a');

    expect(nextLaunch.campaignId, isNot(first.campaignId));
  });

  test('popup selection remains usable when only one ad is active', () async {
    SharedPreferences.setMockInitialValues({});

    final onlyAd = await chooseNextPopupAdForUser([
      ads.first,
    ], userId: 'member-b');

    expect(onlyAd.campaignId, ads.first.campaignId);
  });

  test('bundle total applies five percent to both placement prices', () {
    expect(
      calculateProductAdvertisingTotalUgx(
        spotlightTierUgx: 2000,
        includeSpotlight: true,
        includePopup: true,
      ),
      5700,
    );
    expect(
      calculateProductAdvertisingTotalUgx(
        spotlightTierUgx: 1500,
        includeSpotlight: true,
        includePopup: true,
      ),
      5225,
    );
    expect(
      calculateProductAdvertisingTotalUgx(
        spotlightTierUgx: null,
        includeSpotlight: false,
        includePopup: true,
      ),
      4000,
    );
  });

  test('seller discounts use the same rounded UGX price as checkout', () {
    expect(priceAfterDiscountUgx(1000, null), 1000);
    expect(priceAfterDiscountUgx(1000, 50), 500);
    expect(priceAfterDiscountUgx(1000, 33), 670);
    expect(priceAfterDiscountUgx(1000, 100), 0);
  });

  test('invalid seller discounts are rejected', () {
    expect(() => priceAfterDiscountUgx(1000, 0), throwsArgumentError);
    expect(() => priceAfterDiscountUgx(1000, 101), throwsArgumentError);
  });
}
