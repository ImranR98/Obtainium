// Builds the Material 3 Expressive theme for the app.

import 'package:material_ui/material_ui.dart';

/// Builds the app-wide Material 3 Expressive [ThemeData] for a given
/// [colorScheme]. Expressive character lives here (large rounded shapes,
/// emphasized motion, updated M3 component looks) so it propagates to every
/// screen without per-widget styling.
///
/// When [isTV] is true, focus overlays are strengthened across components so
/// the D-pad focus position is always clearly visible from across the room.
ThemeData buildObtainiumTheme(
  ColorScheme colorScheme,
  String? fontFamily, {
  bool isTV = false,
}) {
  final cardShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(AppRadii.large),
  );
  const buttonShape = StadiumBorder();
  final dialogShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(AppRadii.xlarge),
  );
  final fieldShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(AppRadii.medium),
  );

  // Strong, always-visible focus emphasis for TV. On a television the focus
  // position is the only cursor the user has, so the default M3 focus overlays
  // (12% opacity and only painted when the framework decides the last input
  // was "traditional") are far too subtle.
  WidgetStateProperty<Color?>? focusOverlay(Color focused, {Color? hovered}) {
    if (!isTV) return null;
    return WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.focused)) return focused;
      if (states.contains(WidgetState.hovered)) {
        return hovered ?? focused.withValues(alpha: focused.a * 0.4);
      }
      return null;
    });
  }

  final pillButtonStyle = ButtonStyle(
    shape: const WidgetStatePropertyAll(buttonShape),
    minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
    overlayColor: focusOverlay(colorScheme.primary.withValues(alpha: 0.4)),
  );

  final tvTonalButtonStyle = ButtonStyle(
    shape: const WidgetStatePropertyAll(buttonShape),
    minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
    overlayColor: focusOverlay(colorScheme.onPrimary.withValues(alpha: 0.4)),
  );

  const inputDecoration = InputDecorationThemeData(
    filled: true,
    fillColor: null,
    contentPadding: AppPaddings.inputContent,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    fontFamily: fontFamily,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    cardTheme: CardThemeData(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: cardShape,
      margin: EdgeInsets.zero,
    ),
    dialogTheme: DialogThemeData(shape: dialogShape),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(AppRadii.medium),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadii.xlarge),
        ),
      ),
    ),
    appBarTheme: const AppBarThemeData(centerTitle: false),
    expansionTileTheme: ExpansionTileThemeData(
      shape: cardShape,
      collapsedShape: cardShape,
    ),
    listTileTheme: ListTileThemeData(shape: fieldShape),
    chipTheme: const ChipThemeData(shape: StadiumBorder()),
    // Checkmark/cross on switch thumb when on/off
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith<Icon?>((states) {
        if (states.contains(WidgetState.selected)) {
          return const Icon(Icons.check, size: 16);
        }
        return const Icon(Icons.close, size: 16);
      }),
    ),
    focusColor: isTV ? colorScheme.primary.withValues(alpha: 0.4) : null,
    iconButtonTheme: isTV
        ? IconButtonThemeData(
            style: ButtonStyle(
              overlayColor: focusOverlay(
                colorScheme.primary.withValues(alpha: 0.5),
              ),
            ),
          )
        : null,
    checkboxTheme: isTV
        ? CheckboxThemeData(
            overlayColor: focusOverlay(
              colorScheme.primary.withValues(alpha: 0.5),
            ),
          )
        : null,
    radioTheme: isTV
        ? RadioThemeData(
            overlayColor: focusOverlay(
              colorScheme.primary.withValues(alpha: 0.5),
            ),
          )
        : null,
    segmentedButtonTheme: isTV
        ? SegmentedButtonThemeData(
            style: ButtonStyle(
              overlayColor: focusOverlay(
                colorScheme.primary.withValues(alpha: 0.45),
              ),
            ),
          )
        : null,
    menuButtonTheme: isTV
        ? MenuButtonThemeData(
            style: ButtonStyle(
              overlayColor: focusOverlay(
                colorScheme.primary.withValues(alpha: 0.35),
              ),
            ),
          )
        : null,
    searchBarTheme: const SearchBarThemeData(
      elevation: WidgetStatePropertyAll(0),
    ),
    filledButtonTheme: FilledButtonThemeData(style: tvTonalButtonStyle),
    elevatedButtonTheme: ElevatedButtonThemeData(style: pillButtonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(style: pillButtonStyle),
    textButtonTheme: TextButtonThemeData(style: pillButtonStyle),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(AppRadii.fab),
      ),
      // FAB shadow depth. Tweak these to try different values (M3 default is 6).
      // `elevation` is the resting shadow; the others apply on interaction.
      elevation: 4,
      focusElevation: 6,
      hoverElevation: 8,
      highlightElevation: 6,
    ),
    inputDecorationTheme: inputDecoration,
    dropdownMenuTheme: DropdownMenuThemeData(
      inputDecorationTheme: inputDecoration,
      menuStyle: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(AppRadii.medium),
          ),
        ),
      ),
    ),
    sliderTheme: SliderThemeData(
      // `year2023: false` opts these components into the updated Material 3
      // appearance. The flag is deprecated by Flutter and will be removed once
      // the new look becomes the framework default, at which point these lines
      // (and the `ignore` directives) can simply be deleted with no visual
      // change. There is no replacement API to migrate to in the meantime.
      // Tracking: https://github.com/flutter/flutter/issues/162186
      // ignore: deprecated_member_use
      year2023: false,
      activeTrackColor: colorScheme.primary,
      inactiveTrackColor: colorScheme.surfaceContainerHighest,
      thumbColor: colorScheme.primary,
      overlayColor: colorScheme.primary.withValues(alpha: 0.12),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      // See the note on `sliderTheme.year2023` above; no replacement API exists
      // and this can be removed once the M3 look is the framework default.
      // Tracking: https://github.com/flutter/flutter/issues/162186
      // ignore: deprecated_member_use
      year2023: false,
    ),
  );
}

/// Corner radius for the outer corners of a connected tile run.
const double connectedTileBigRadius = 24;

/// Corner radius for the inner (joined) corners of a connected tile run.
const double connectedTileSmallRadius = 6;

BorderRadius positionalTileRadius({
  required bool isFirst,
  required bool isLast,
}) {
  return BorderRadius.vertical(
    top: Radius.circular(
      isFirst ? connectedTileBigRadius : connectedTileSmallRadius,
    ),
    bottom: Radius.circular(
      isLast ? connectedTileBigRadius : connectedTileSmallRadius,
    ),
  );
}

abstract final class ExpressiveMotion {
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;
  static const Duration short = Durations.short4;
  static const Duration medium = Durations.medium2;
}

abstract final class AppSpacings {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double elementGap = sm;
  static const double sectionGap = xl;
  static const double connectedGap = 3;
  static const double listGap = xs;
}

abstract final class AppPaddings {
  static const EdgeInsets pageHorizontal = EdgeInsets.symmetric(
    horizontal: AppSpacings.lg,
  );
  static const EdgeInsets page = EdgeInsets.fromLTRB(
    AppSpacings.lg, 0, AppSpacings.lg, 0,
  );
  static const EdgeInsets cardInner = EdgeInsets.all(AppSpacings.lg);
  static const EdgeInsets inputContent = EdgeInsets.symmetric(
    horizontal: AppSpacings.lg,
    vertical: AppSpacings.lg,
  );
  static const EdgeInsets listOuter = EdgeInsets.fromLTRB(
    AppSpacings.md, AppSpacings.xs, AppSpacings.md, AppSpacings.xs,
  );
  static const EdgeInsets rowHorizontal = EdgeInsets.symmetric(
    horizontal: AppSpacings.lg,
  );
  static const EdgeInsets sliderTile = EdgeInsets.fromLTRB(
    AppSpacings.lg, AppSpacings.sm, AppSpacings.lg, AppSpacings.sm,
  );
  static const EdgeInsets sectionHeader = EdgeInsets.fromLTRB(
    AppSpacings.lg, AppSpacings.xl, AppSpacings.lg, AppSpacings.sm,
  );
  static const EdgeInsets listSectionHeader = EdgeInsets.fromLTRB(
    28, 0, 28, AppSpacings.sm,
  );
}

abstract final class AppRadii {
  static const double inline = 4;
  static const double xs = 8;
  static const double small = 12;
  static const double medium = 16;
  static const double fab = 20;
  static const double large = 24;
  static const double xlarge = 28;
}

abstract final class AppIconSizes {
  static const double small = 16;
  static const double medium = 20;
  static const double large = 24;
}

/// The type style used for section labels throughout the app.
TextStyle? sectionHeaderTextStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: Theme.of(context).colorScheme.onSurface,
    );
