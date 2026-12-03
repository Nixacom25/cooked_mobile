import 'package:google_fonts/google_fonts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'dart:ui';
import '../../../core/theme/app_theme.dart';
import '../../../core/l10n/l10n.dart';

class ProfileSignupStep extends StatefulWidget {
  final VoidCallback onSignupEmail;
  final VoidCallback onSignupGoogle;
  final VoidCallback onSignupApple;
  final VoidCallback onGuest;
  /// "Already have an account? Sign in".
  final VoidCallback onSignIn;
  final bool isAppleEnabled;

  const ProfileSignupStep({
    super.key,
    required this.onSignupEmail,
    required this.onSignupGoogle,
    required this.onSignupApple,
    required this.onGuest,
    required this.onSignIn,
    this.isAppleEnabled = true,
  });

  @override
  State<ProfileSignupStep> createState() => _ProfileSignupStepState();
}

class _ProfileSignupStepState extends State<ProfileSignupStep>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  late Animation<double> _titleOpacity;
  late Animation<Offset> _titleSlide;

  late Animation<double> _infoOpacity;
  late Animation<Offset> _infoSlide;

  late List<Animation<double>> _btnOpacities;
  late List<Animation<Offset>> _btnSlides;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200));

    Animation<double> createOpacity(double start, double end) {
      return Tween<double>(begin: 0.0, end: 1.0).animate(
        CurvedAnimation(
          parent: _controller,
          curve: Interval(start, end.clamp(0.0, 1.0), curve: Curves.easeOut)));
    }

    Animation<Offset> createSlide(double start, double end) {
      return Tween<Offset>(
        begin: const Offset(0, 0.15),
        end: Offset.zero).animate(
        CurvedAnimation(
          parent: _controller,
          curve: Interval(
            start,
            end.clamp(0.0, 1.0),
            curve: Curves.easeOutCubic)));
    }

    _titleOpacity = createOpacity(0.0, 0.3);
    _titleSlide = createSlide(0.0, 0.3);

    _infoOpacity = createOpacity(0.2, 0.5);
    _infoSlide = createSlide(0.2, 0.5);

    _btnOpacities = [];
    _btnSlides = [];
    double currentDelay = 0.4;
    for (int i = 0; i < 3; i++) {
      _btnOpacities.add(createOpacity(currentDelay, currentDelay + 0.3));
      _btnSlides.add(createSlide(currentDelay, currentDelay + 0.3));
      currentDelay += 0.15;
    }

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Column(
          children: [
            // 1. Top Section + Image in Stack with top white gradient blending over subtitle text
            Expanded(
              child: Stack(
                children: [
                  // Image with gradient mask (same approach as step 1)
                  Positioned.fill(
                    child: FadeTransition(
                      opacity: _infoOpacity,
                      child: SlideTransition(
                        position: _infoSlide,
                        child: ShaderMask(
                          shaderCallback: (rect) {
                            return LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                context.colors.pageBackground.withValues(alpha: 0.3),
                                context.colors.pageBackground.withValues(alpha: 0.6),
                                context.colors.pageBackground,
                                context.colors.pageBackground.withValues(alpha: 0.6),
                                context.colors.pageBackground.withValues(alpha: 0.3),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.10, 0.15, 0.25, 0.75, 0.85, 1.0]).createShader(rect);
                          },
                          blendMode: BlendMode.dstIn,
                          child: Image.asset(
                            // The jpeg is a dedicated dark-mode version of this
                            // illustration (dark backdrop, light text) - the png
                            // alone would show its own light background in dark mode.
                            Theme.of(context).brightness == Brightness.dark
                                ? 'assets/onboarding/step24.jpeg'
                                : 'assets/onboarding/step24.webp',
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            errorBuilder: (context, error, stackTrace) => Container(
                              color: context.colors.pageBackground,
                              alignment: Alignment.center,
                              child: Icon(Icons.fastfood, color: context.colors.border))))))),

                  // Header Text Section on top of gradient mask
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 8.h),
                      child: FadeTransition(
                        opacity: _titleOpacity,
                        child: SlideTransition(
                          position: _titleSlide,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.l10n.onbSavePlan,
                                style: GoogleFonts.rubik(
                                  fontSize: 32.sp,
                                  fontWeight: FontWeight.w500,
                                  color: context.colors.textPrimary,
                                  height: 1.15)),
                              SizedBox(height: 10.h),
                              Text(
                                context.l10n.onbKeepEverything,
                                style: GoogleFonts.poppins(
                                  fontSize: 15.sp,
                                  color: context.colors.textPrimary,
                                  height: 1.3)),
                            ]))))),
                ],
              ),
            ),

            // 3. Social Buttons at bottom (clean white background)
            Padding(
              padding: EdgeInsets.fromLTRB(24.w, 4.h, 24.w, 16.h),
              child: SafeArea(
                top: false,
                bottom: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FadeTransition(
                      opacity: _btnOpacities[0],
                      child: SlideTransition(
                        position: _btnSlides[0],
                        child: _buildAuthButton(
                          onPressed: widget.onSignupGoogle,
                          icon: 'google.svg',
                          label: context.l10n.authSignInWithGoogle))),
                    SizedBox(height: 12.h),

                    FadeTransition(
                      opacity: _btnOpacities[1],
                      child: SlideTransition(
                        position: _btnSlides[1],
                        child: _buildAuthButton(
                          onPressed: widget.onSignupApple,
                          icon: 'apple.svg',
                          label: context.l10n.authSignInWithApple,
                          isEnabled: widget.isAppleEnabled,
                          iconColor: Theme.of(context).brightness == Brightness.dark
                              ? Colors.white
                              : context.colors.textPrimary))),
                    SizedBox(height: 12.h),

                    FadeTransition(
                      opacity: _btnOpacities[2],
                      child: SlideTransition(
                        position: _btnSlides[2],
                        child: _buildAuthButton(
                          onPressed: widget.onSignupEmail,
                          icon: 'email.svg',
                          label: context.l10n.authSignInWithEmail,
                          iconColor: context.colors.textPrimary))),
                    SizedBox(height: 12.h),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onSignIn,
                      child: Text.rich(
                        TextSpan(
                          text: context.l10n.welcomeHaveAccount,
                          children: [
                            TextSpan(
                              text: context.l10n.commonSignIn,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: context.colors.accent)),
                          ]),
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          fontSize: 14.sp,
                          color: context.colors.textPrimary))),
                  ]))),
          ]);
      });
  }

  Widget _buildAuthButton({
    required VoidCallback onPressed,
    required String icon,
    required String label,
    bool isEnabled = true,
    Color? iconColor,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 52.h,
      child: Opacity(
        opacity: isEnabled ? 1.0 : 0.5,
        child: ElevatedButton(
          onPressed: isEnabled ? onPressed : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: context.colors.pageBackground,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(32.r))),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SvgPicture.asset(
                'assets/icones/$icon',
                height: 22.sp,
                width: 22.sp,
                colorFilter: iconColor != null
                    ? ColorFilter.mode(iconColor, BlendMode.srcIn)
                    : null,
                placeholderBuilder: (context) => Icon(
                  Icons.login,
                  color: context.colors.textPrimary,
                  size: 22.sp)),
              SizedBox(width: 12.w),
              Text(
                isEnabled ? label : context.l10n.commonSoonSuffix(label),
                style: GoogleFonts.rubik(fontSize: 15.sp,
                  fontWeight: FontWeight.w500,
                  color: isEnabled ? context.colors.textPrimary : Colors.grey)),
            ]))));
  }
}
