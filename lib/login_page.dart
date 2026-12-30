part of 'main.dart';

class _SignIn extends StatefulWidget {
  const _SignIn(this.w);
  final Workspace w;
  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  final name = TextEditingController(), password = TextEditingController();
  bool busy = false, hidden = true;
  bool checking = false, reachable = false;
  LoginFailure? error;

  @override
  void dispose() {
    name.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> checkConnection() async {
    if (busy || checking) return;
    setState(() {
      checking = true;
      reachable = false;
      error = null;
    });
    LoginFailure? failure;
    try {
      await checkOyudentConnection(client: w.apiClient);
    } on LoginFailure catch (e) {
      failure = e;
    } catch (_) {
      failure = LoginFailure.unexpected;
    }
    if (!mounted) return;
    setState(() {
      checking = false;
      reachable = failure == null;
      error = failure;
    });
  }

  Future<void> submit() async {
    if (busy || checking) return;
    if (name.text.trim().isEmpty || password.text.isEmpty) {
      setState(() {
        reachable = false;
        error = LoginFailure.missing;
      });
      return;
    }
    setState(() {
      busy = true;
      reachable = false;
      error = null;
    });
    try {
      final session = await w.authenticate(name.text.trim(), password.text);
      if (!mounted) return;
      password.clear();
      w.enter(account: session);
    } on LoginFailure catch (e) {
      if (mounted) {
        setState(() {
          error = e;
          busy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          error = LoginFailure.unexpected;
          busy = false;
        });
      }
    }
  }

  Widget mark({bool dark = false}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const CustomPaint(size: Size.square(43), painter: _Mark()),
      gap(12),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label(
              'Oyudent',
              size: 22,
              weight: FontWeight.w900,
              color: dark ? white : ink,
            ),
            Text(
              'WAREHOUSE    v$demoVersion',
              style: txt(
                10,
                FontWeight.w700,
                dark ? onNavyMuted : muted,
              ).copyWith(letterSpacing: 1),
            ),
          ],
        ),
      ),
    ],
  );

  Widget entry(bool narrow) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: narrow ? 20 : 42,
      vertical: narrow ? 24 : 42,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (narrow) ...[mark(), gap(28)],
        label(t('Sign in', 'Нэвтрэх'), size: 28, weight: FontWeight.w800),
        gap(6),
        Text(
          t(
            'Use your Oyudent account to sign in.',
            'Оюудентийн бүртгэлээрээ нэвтэрнэ үү.',
          ),
          style: txt(14, FontWeight.w400, muted),
        ),
        gap(24),
        TextField(
          key: const ValueKey('login-name'),
          enabled: !busy,
          controller: name,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: t('Username', 'Нэвтрэх нэр'),
            prefixIcon: const Icon(Icons.person_outline_rounded),
          ),
        ),
        gap(16),
        TextField(
          key: const ValueKey('login-password'),
          enabled: !busy,
          controller: password,
          obscureText: hidden,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => submit(),
          decoration: InputDecoration(
            labelText: t('Password', 'Нууц үг'),
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              tooltip: hidden
                  ? t('Show password', 'Нууц үг харуулах')
                  : t('Hide password', 'Нууц үг нуух'),
              onPressed: () => setState(() => hidden = !hidden),
              icon: Icon(
                hidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
              ),
            ),
          ),
        ),
        if (error != null) ...[
          gap(10),
          Text(error!.message(w.mn), style: txt(13, FontWeight.w500, red)),
        ] else if (reachable) ...[
          gap(10),
          Text(
            t(
              'Connected to Oyudent. Sign in to continue.',
              'Оюуденттэй холбогдлоо. Үргэлжлүүлэхийн тулд нэвтэрнэ үү.',
            ),
            style: txt(13, FontWeight.w500, indigo),
          ),
        ],
        gap(20),
        FilledButton(
          key: const ValueKey('login-submit'),
          onPressed: busy || checking ? null : submit,
          child: busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(t('Sign in', 'Нэвтрэх')),
        ),
        gap(4),
        TextButton.icon(
          key: const ValueKey('login-check'),
          onPressed: busy || checking ? null : checkConnection,
          icon: checking
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.wifi_find_rounded, size: 18),
          label: Text(t('Check connection', 'Холболт шалгах')),
        ),
        gap(12),
        Row(
          children: [
            const Expanded(child: Divider()),
            gap(10),
            label(
              t('On this device', 'Энэ төхөөрөмж дээр'),
              color: muted,
              size: 12,
            ),
            gap(10),
            const Expanded(child: Divider()),
          ],
        ),
        gap(16),
        _LocalAIAction(w, login: true, disabled: busy || checking),
        gap(6),
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          children: [
            TextButton.icon(
              key: const ValueKey('login-ai'),
              icon: const Icon(Icons.auto_awesome_rounded, size: 16),
              label: Text(t('Product assistant', 'Барааны туслах')),
              onPressed: busy ? null : () => w.enter(ai: true),
            ),
            TextButton(
              key: const ValueKey('login-local'),
              onPressed: busy ? null : () => w.enter(),
              child: Text(t('Continue with demo', 'Туршилтын горимоор орох')),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, b) {
          final narrow = b.maxWidth < 850;
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: b.maxHeight),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: narrow ? 12 : 32,
                  vertical: 18,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: narrow ? 456 : 980),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            children: [
                              if (w.updates != null)
                                _UpdateButton(
                                  w,
                                  login: true,
                                  disabled: busy || checking,
                                ),
                              TextButton.icon(
                                key: const ValueKey('login-language'),
                                onPressed: () {
                                  w.mn = !w.mn;
                                  w.commit();
                                },
                                icon: const Icon(
                                  Icons.language_rounded,
                                  size: 18,
                                ),
                                label: Text(w.mn ? 'English' : 'Монгол'),
                              ),
                            ],
                          ),
                        ),
                        gap(8),
                        Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: cardSurface,
                            borderRadius: radius(24),
                            border: Border.all(color: panelEdge),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x1621344d),
                                offset: Offset(0, 12),
                                blurRadius: 36,
                              ),
                            ],
                          ),
                          child: narrow
                              ? entry(true)
                              : IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: DecoratedBox(
                                          decoration: const BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                navy,
                                                Color(0xff163561),
                                                Color(0xff224e96),
                                              ],
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                            ),
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(34),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                mark(dark: true),
                                                gap(38),
                                                Text(
                                                  t('Warehouse', 'Агуулах'),
                                                  style: txt(
                                                    40,
                                                    FontWeight.w900,
                                                    white,
                                                  ),
                                                ),
                                                gap(14),
                                                Row(
                                                  children: [
                                                    branchMark(Branch.oyudent),
                                                    gap(7),
                                                    label(
                                                      'Oyudent',
                                                      color: onNavy,
                                                      weight: FontWeight.w600,
                                                    ),
                                                    gap(20),
                                                    branchMark(Branch.centech),
                                                    gap(7),
                                                    label(
                                                      'Centech',
                                                      color: onNavy,
                                                      weight: FontWeight.w600,
                                                    ),
                                                  ],
                                                ),
                                                gap(16),
                                                const Expanded(
                                                  child: CustomPaint(
                                                    painter: _LoginGrid(),
                                                    child: WarehouseArt(),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(child: entry(false)),
                                    ],
                                  ),
                                ),
                        ),
                        gap(14),
                        Text(
                          t(
                            'Demo changes stay on this device. Sign in to work with live stock.',
                            'Туршилтын өөрчлөлт зөвхөн энэ төхөөрөмжид хадгалагдана. Бодит үлдэгдэлтэй ажиллахын тулд нэвтэрнэ үү.',
                          ),
                          textAlign: TextAlign.center,
                          style: txt(12, FontWeight.w400, muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _LoginGrid extends CustomPainter {
  const _LoginGrid();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final grid = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0x4784baff), Color(0x0084baff)],
        radius: .74,
      ).createShader(bounds)
      ..strokeWidth = 1;
    final rise = size.width * .33;
    for (double y = -rise; y < size.height; y += 22) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y + rise), grid);
      canvas.drawLine(Offset(size.width, y), Offset(0, y + rise), grid);
    }
  }

  @override
  bool shouldRepaint(_LoginGrid oldDelegate) => false;
}
