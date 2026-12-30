part of 'main.dart';

enum _Page {
  overview,
  inventory,
  receipts,
  transfers,
  locations,
  products,
  history,
  references,
  count,
  incoming,
  scan,
  planning,
}

const _navigationIcons = {
  _Page.overview: Icons.grid_view_rounded,
  _Page.inventory: Icons.inventory_2_outlined,
  _Page.incoming: Icons.local_shipping_outlined,
  _Page.receipts: Icons.move_to_inbox_outlined,
  _Page.transfers: Icons.swap_horiz_rounded,
  _Page.locations: Icons.warehouse_outlined,
  _Page.products: Icons.category_outlined,
  _Page.history: Icons.history_rounded,
  _Page.references: Icons.tune_rounded,
  _Page.count: Icons.fact_check_outlined,
  _Page.scan: Icons.qr_code_scanner_rounded,
  _Page.planning: Icons.insights_rounded,
};

enum _Filter {
  all,
  available,
  low,
  empty,
  expiry,
  expired,
  attention,
  incomplete,
}

class _Home extends StatefulWidget {
  const _Home(this.model);
  final Workspace model;
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (w.launchAI) {
      w.launchAI = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) addWithAI();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) w.flushDrafts();
  }

  @override
  Future<ui.AppExitResponse> didRequestAppExit() async {
    await w.flushDrafts();
    return ui.AppExitResponse.exit;
  }

  Workspace get w => widget.model;
  String t(String en, String mn) => w.t(en, mn);
  final scroll = ScrollController();
  final scaffold = GlobalKey<ScaffoldState>();
  _Page section = _Page.overview;
  bool dispatchOnly = false, negativeOnly = false;
  _Filter filter = _Filter.all;
  // The current Go stock feed does not include minimums. A view-only
  // threshold stays in this signed-in home, keyed by the actual site ID.
  final _alertLimits = <String, int>{};
  int? get alertLimit {
    final source = w.remote;
    if (source == null || !source.stockAvailable || source.hasStockMinimums) {
      return null;
    }
    return _alertLimits[source.branchId] ?? 0;
  }

  String query = '', category = '', catalogBrand = '';
  String? openProduct, countTarget, countVariant;
  void countStock([String? id]) {
    go(_Page.count, _Filter.all, id);
  }

  ActionType? historyFilter;
  _ActivityKind activityFilter = _ActivityKind.all;

  final search = TextEditingController();
  final focus = FocusNode();
  final historySearch = TextEditingController();
  final pickSearch = TextEditingController();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    w.flushDrafts();
    scroll.dispose();
    search.dispose();
    focus.dispose();
    historySearch.dispose();
    pickSearch.dispose();
    super.dispose();
  }

  void update(VoidCallback run) => setState(run);
  void top() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void go(
    _Page page, [
    _Filter f = _Filter.all,
    String? target,
    String? variantId,
  ]) {
    focus.unfocus();
    if (scaffold.currentState?.isDrawerOpen ?? false) {
      scaffold.currentState!.closeDrawer();
    }
    setState(() {
      section = page;
      dispatchOnly = false;
      negativeOnly = false;
      countTarget = target;
      countVariant = variantId;
      openProduct = null;
      query = '';
      category = '';
      catalogBrand = '';
      filter = f;
      historyFilter = null;
      activityFilter = _ActivityKind.all;

      search.clear();
      historySearch.clear();
    });
    top();
  }

  String pageTitle(_Page p) => switch (p) {
    _Page.overview => t('Overview', 'Ерөнхий тойм'),
    _Page.inventory => t('Inventory', 'Бараа материал'),
    _Page.history => t('Activity', 'Хөдөлгөөн'),
    _Page.incoming => t('Incoming invoices', 'Ирэх падаан'),
    _Page.receipts => t('Receipts', 'Орлого'),
    _Page.transfers => t('Transfers', 'Шилжүүлэг'),
    _Page.locations => t('Warehouses', 'Агуулах'),
    _Page.products => t('All products', 'Бүх бараа'),
    _Page.count => w.action(ActionType.count),
    _Page.scan => t('Shelf scan', 'Тавиур уншуулах'),
    _Page.planning => t('Stock forecast', 'Нөөцийн тооцоо'),
    _Page.references => t('Reference data', 'Туслах утга'),
  };
  void tell(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 3)),
      );
  }

  Future<void> reset() async {
    if (scaffold.currentState?.isDrawerOpen ?? false) {
      scaffold.currentState!.closeDrawer();
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('Reset demo data?', 'Жишээ өгөгдлийг сэргээх үү?')),
        content: Text(
          t(
            'This restores the original stock and activity for both branches and removes your local demo changes.',
            'Хоёр салбарын туршилтын өөрчлөлтийг устгаж, анхны бараа, хөдөлгөөнийг сэргээнэ.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Cancel', 'Болих')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('Reset', 'Сэргээх')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      w.book = StockBook.demo();
      w.invoices = InvoiceBook.demo(w.book);
      w.locations = Locations();
      w.refs = References();
      w.learning.stop();
      w.learning = MatchLearning();
      w._deviceAiDefault = null;
      w.localAI = false;
      w.readerModel = 'auto';
      w.productAI = false;
      w.productModel = 'auto';
      w.requests.clear();
      w.drafts.clear();
      w.arrivals.clear();
      w.translations.clear();
      w.languageTerms.clear();
      w.counts = CountBatches();
      w.loadFailed = false;
      w.commit();
      go(_Page.overview);
      tell(t('Demo data restored', 'Жишээ өгөгдлийг сэргээв'));
    }
  }

  bool _collapsed = false;

  Widget sidebar({bool rail = false}) {
    final dispatch = w.invoices
        .transfers(w.branch)
        .where((d) => _TransferStage.of(d)?.awaitingDispatch == true)
        .length;
    final deliveries = w.incomingPending.length;
    final compact = MediaQuery.sizeOf(context).height < 990;
    const divider = Color(0xff304562);
    final account = w.session?.displayName ?? t('Demo mode', 'Туршилтын горим');
    final sessionAction = w.connected
        ? t('Sign out', 'Гарах')
        : t('Sign in', 'Нэвтрэх');
    final refresh = t('Refresh', 'Шинэчлэх');
    final issue = w.onlineError.isNotEmpty || w.invoiceError.isNotEmpty;
    void changeAccount() {
      if (scaffold.currentState?.isDrawerOpen ?? false) {
        scaffold.currentState!.closeDrawer();
      }
      w.signOut();
    }

    Widget heading(String title) => Padding(
      padding: EdgeInsets.fromLTRB(
        rail ? 6 : 13,
        compact ? 12 : 21,
        6,
        compact ? 8 : 10,
      ),
      child: Row(
        children: [
          if (!rail) ...[
            Text(
              title.toUpperCase(),
              style: txt(
                10.5,
                FontWeight.w700,
                onNavyMuted,
              ).copyWith(letterSpacing: 1.35),
            ),
            gap(12),
          ],
          const Expanded(child: Divider(color: divider, height: 1)),
        ],
      ),
    );
    Widget nav(
      IconData icon,
      String name,
      VoidCallback tap, {
      bool active = false,
      int count = 0,
    }) {
      final link = Semantics(
        selected: active,
        button: true,
        child: Material(
          color: active ? const Color(0xff2d62eb) : Colors.transparent,
          borderRadius: radius(10),
          child: InkWell(
            hoverColor: const Color(0x16ffffff),
            focusColor: const Color(0x33ffffff),
            onTap: tap,
            borderRadius: radius(10),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: rail ? 0 : 13,
                vertical: compact ? 7 : 10,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (count > 0 && rail)
                    Badge.count(
                      count: count,
                      child: Icon(
                        icon,
                        color: active ? white : onNavyMuted,
                        size: 21,
                      ),
                    )
                  else
                    Icon(icon, color: active ? white : onNavyMuted, size: 21),
                  if (!rail) ...[
                    gap(12),
                    Expanded(
                      child: label(
                        name,
                        lines: 2,
                        weight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? white : onNavy,
                      ),
                    ),
                    if (count > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xff385373),
                          borderRadius: radius(7),
                        ),
                        child: label(
                          count > 99 ? '99+' : '$count',
                          size: 11.5,
                          color: white,
                          weight: FontWeight.w700,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
      return Padding(
        padding: EdgeInsets.only(bottom: compact ? 3 : 5),
        child: rail ? Tooltip(message: name, child: link) : link,
      );
    }

    return ColoredBox(
      color: navy,
      child: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: compact ? 68 : 76,
              child: Padding(
                padding: EdgeInsets.only(
                  left: rail ? 0 : 22,
                  right: rail ? 0 : 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (rail && w.updates != null)
                      _UpdateButton(w, rail: true)
                    else
                      const CustomPaint(
                        size: Size.square(38),
                        painter: _Mark(),
                      ),
                    if (!rail) ...[
                      gap(11),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(
                                'Oyudent',
                                weight: FontWeight.w900,
                                size: 21,
                                color: white,
                              ),
                              Text(
                                'WAREHOUSE   v$demoVersion',
                                style: txt(
                                  10,
                                  FontWeight.w700,
                                  onNavyMuted,
                                ).copyWith(letterSpacing: .85),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (w.updates != null) _UpdateButton(w),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(color: divider, height: 1),
            Expanded(
              child: ListView(
                primary: false,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  heading(t('Workspace', 'Үндсэн цэс')),
                  for (final p in [
                    _Page.overview,
                    _Page.inventory,
                    _Page.products,
                    _Page.locations,
                    _Page.scan,
                    _Page.planning,
                  ])
                    nav(
                      _navigationIcons[p]!,
                      p == _Page.products && w.pendingProducts.isNotEmpty
                          ? '${pageTitle(p)} (${w.pendingProducts.length})'
                          : pageTitle(p),
                      () => go(p),
                      active: section == p,
                    ),
                  nav(
                    Icons.auto_awesome_outlined,
                    t('Add with AI', 'AI-аар бараа нэмэх'),
                    addWithAI,
                  ),
                  if (windowsReader)
                    nav(
                      Icons.memory_rounded,
                      t('Local AI settings', 'Дотоод AI тохиргоо'),
                      () {
                        if (scaffold.currentState?.isDrawerOpen ?? false) {
                          scaffold.currentState!.closeDrawer();
                        }
                        showLocalAI(context, w);
                      },
                    ),
                  heading(t('Operations', 'Үйлдэл')),
                  for (final p in [
                    _Page.incoming,
                    _Page.receipts,
                    _Page.transfers,
                  ])
                    nav(
                      _navigationIcons[p]!,
                      pageTitle(p),
                      () => go(p),
                      active: section == p,
                      count: p == _Page.incoming
                          ? deliveries
                          : p == _Page.transfers
                          ? dispatch
                          : 0,
                    ),
                  for (final p in [
                    _Page.count,
                    _Page.history,
                    _Page.references,
                  ])
                    nav(
                      _navigationIcons[p]!,
                      pageTitle(p),
                      () => go(p),
                      active: section == p,
                      count: p == _Page.count ? w.syncChecks.length : 0,
                    ),
                  if (MediaQuery.sizeOf(context).width < 490)
                    nav(
                      w.dark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      w.dark
                          ? t('Silver mode', 'Цайвар горим')
                          : t('Dark mode', 'Бараан горим'),
                      () {
                        w.dark = !w.dark;
                        w.commit();
                      },
                    ),
                ],
              ),
            ),
            Container(
              margin: EdgeInsets.all(rail ? 8 : 12),
              padding: EdgeInsets.fromLTRB(
                rail ? 0 : 12,
                rail ? 4 : 12,
                rail ? 0 : 10,
                3,
              ),
              decoration: BoxDecoration(
                color: const Color(0xff1b304e),
                border: Border.all(color: divider),
                borderRadius: radius(12),
              ),
              child: Column(
                children: [
                  if (!rail)
                    Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 9,
                          color: !w.connected
                              ? onNavyMuted
                              : issue
                              ? const Color(0xffffb454)
                              : const Color(0xff43dab6),
                        ),
                        gap(9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(
                                account,
                                weight: FontWeight.w700,
                                size: 13.5,
                                color: white,
                              ),
                              gap(2),
                              label(
                                !w.connected
                                    ? t(
                                        'Local data only',
                                        'Зөвхөн энэ төхөөрөмжид',
                                      )
                                    : issue
                                    ? t('Check connection', 'Холболт шалгах')
                                    : t('Online · MNT', 'Онлайн · MNT'),
                                size: 12,
                                color: onNavyMuted,
                                lines: 2,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  Flex(
                    direction: rail ? Axis.vertical : Axis.horizontal,
                    mainAxisSize: rail ? MainAxisSize.min : MainAxisSize.max,
                    children: [
                      if (rail)
                        IconButton(
                          key: const ValueKey('account-action'),
                          tooltip: '$account · $sessionAction',
                          onPressed: changeAccount,
                          icon: Icon(
                            w.connected
                                ? Icons.logout_rounded
                                : Icons.login_rounded,
                            color: onNavy,
                            size: 19,
                          ),
                        )
                      else
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const ValueKey('account-action'),
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                foregroundColor: onNavy,
                              ),
                              onPressed: changeAccount,
                              icon: Icon(
                                w.connected
                                    ? Icons.logout_rounded
                                    : Icons.login_rounded,
                                size: 18,
                              ),
                              label: Text(sessionAction),
                            ),
                          ),
                        ),
                      if (w.connected)
                        IconButton(
                          key: const ValueKey('refresh-warehouse'),
                          tooltip: refresh,
                          onPressed: w.onlineBusy || w.sending
                              ? null
                              : () => w.refreshOnline(),
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                          color: onNavy,
                          disabledColor: onNavyMuted,
                        )
                      else
                        IconButton(
                          tooltip: t('Reset demo', 'Дахин эхлэх'),
                          onPressed: reset,
                          icon: const Icon(
                            Icons.restart_alt_rounded,
                            size: 20,
                            color: onNavy,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void searchFor(String value) {
    setState(() {
      if (section == _Page.products) {
        query = value;
        openProduct = null;
        return;
      }
      if (section != _Page.inventory) {
        category = '';
        catalogBrand = '';
        filter = _Filter.all;
      }
      section = _Page.inventory;
      query = value;
      openProduct = null;
    });
    top();
  }

  Widget searchBar(bool compact) => SizedBox(
    height: 43,
    child: TextField(
      controller: search,
      focusNode: focus,
      onChanged: searchFor,
      onSubmitted: searchFor,
      style: txt(14),
      decoration: InputDecoration(
        hintText: t(
          'Search products, REF, lot or shelf',
          'Бараа, REF, цуврал, тавиур хайх',
        ),
        prefixIcon: ProductScanButton(
          key: const ValueKey('catalog-scan'),
          w: w,
          onCode: (v) {
            search.text = v;
            searchFor(v);
          },
        ),
        suffixIcon: search.text.isNotEmpty
            ? IconButton(
                onPressed: () {
                  search.clear();
                  searchFor('');
                },
                icon: const Icon(Icons.close_rounded, size: 18),
              )
            : compact
            ? null
            : Padding(
                padding: const EdgeInsets.all(9),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    border: Border.all(color: line),
                    color: cardSurface,
                    borderRadius: radius(5),
                  ),
                  child: Text('Ctrl K', style: txt(11, FontWeight.w500, muted)),
                ),
              ),
        fillColor: lightSilver,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: line),
          borderRadius: radius(10),
        ),
      ),
    ),
  );
  Widget branchPicker() {
    final options = w.connected
        ? [
            for (final option in w.branchChoices)
              (option.id, option.branch, option.label),
          ]
        : [
            for (final b in Branch.values)
              (b.name, b, b == Branch.oyudent ? 'Oyudent' : 'Centech'),
          ];
    final selectedId = w.connected ? w.branchIds[w.branch] : w.branch.name;
    final caption = w.connected
        ? w.selectedBranch?.label ?? t('Select branch', 'Салбар сонгох')
        : w.branchName;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final accent = w.branch == Branch.centech ? teal : indigo;
    return PopupMenuButton<String>(
      tooltip: t('Switch branch', 'Салбар солих'),
      position: PopupMenuPosition.under,
      enabled: options.isNotEmpty && !w.sending,
      initialValue: selectedId,
      onSelected: (id) {
        final picked = options.where((o) => o.$1 == id).firstOrNull;
        if (picked == null || picked.$1 == selectedId) return;
        w.chooseBranch(picked.$2, id: id);
        go(section);
      },
      itemBuilder: (_) => [
        for (final (id, branch, name) in options)
          PopupMenuItem(
            key: ValueKey('switch-branch-$id'),
            value: id,
            child: Row(
              children: [
                branchMark(branch),
                gap(10),
                Expanded(child: Text(name, style: txt(13, FontWeight.w600))),
                if (id == selectedId) ...[
                  gap(8),
                  Icon(Icons.check_rounded, color: accent, size: 18),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        height: 41,
        constraints: BoxConstraints(
          maxWidth: compact
              ? math.min(184, MediaQuery.sizeOf(context).width * .47)
              : 234,
        ),
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 9),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .07),
          border: Border.all(color: accent.withValues(alpha: .24)),
          borderRadius: radius(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selectedId == null)
              Icon(Icons.warehouse_outlined, size: 19, color: accent)
            else
              branchMark(w.branch),
            gap(7),
            Flexible(
              child: label(
                caption,
                color: accent,
                weight: FontWeight.w700,
                lines: 1,
                size: compact ? 13 : 14,
              ),
            ),
            gap(6),
            Icon(Icons.expand_more_rounded, size: 17, color: accent),
          ],
        ),
      ),
    );
  }

  Widget header(bool mobile, double width) {
    final tiny = width < 385;
    final limit = alertLimit;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardSurface,
        border: Border(bottom: BorderSide(color: panelEdge)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: mobile ? 12 : 20,
          vertical: mobile ? 8 : 14,
        ),
        child: Row(
          children: [
            if (mobile)
              IconButton(
                onPressed: () => scaffold.currentState!.openDrawer(),
                icon: const Icon(Icons.menu_rounded),
                tooltip: t('Menu', 'Цэс'),
              )
            else ...[
              IconButton(
                key: const ValueKey('toggle-navigation'),
                tooltip: _collapsed
                    ? t('Expand menu', 'Цэс дэлгэх')
                    : t('Collapse menu', 'Цэс хураах'),
                onPressed: () => setState(() => _collapsed = !_collapsed),
                icon: Icon(
                  _collapsed
                      ? Icons.menu_open_rounded
                      : Icons.view_sidebar_outlined,
                  color: muted,
                  size: 23,
                ),
              ),
              gap(12),
            ],
            if (!mobile)
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 490),
                    child: searchBar(width < 1050),
                  ),
                ),
              ),
            if (!mobile) const SizedBox(width: 20),
            if (mobile) const Spacer(),
            if (!mobile || width >= 490) themeButton(),
            if (!tiny)
              IconButton(
                tooltip: t('Stock alerts', 'Анхаарах бараа'),
                onPressed: () => go(_Page.inventory, _Filter.attention),
                icon: Stack(
                  children: [
                    Icon(
                      Icons.notifications_none_rounded,
                      size: 24,
                      color: ink,
                    ),
                    if (w.book.items.any(
                      (item) => item.branch == w.branch && flagged(item, limit),
                    ))
                      Positioned(
                        top: 1,
                        right: 2,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: red,
                            border: Border.all(color: white, width: 1.4),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            SizedBox(width: mobile ? 3 : 12),
            TextButton(
              onPressed: () {
                w.mn = !w.mn;
                w.commit();
              },
              style: TextButton.styleFrom(
                foregroundColor: ink,
                minimumSize: const Size(46, 42),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.language, size: 18, color: muted),
                  gap(5),
                  Text(w.mn ? 'MN' : 'EN'),
                ],
              ),
            ),
            SizedBox(width: mobile ? 5 : 14),
            if (!mobile) ...[
              Container(height: 24, width: 1, color: line),
              gap(19),
            ],
            branchPicker(),
          ],
        ),
      ),
    );
  }

  Widget themeButton() => IconButton(
    key: const ValueKey('theme-toggle'),
    tooltip: w.dark
        ? t('Silver mode', 'Цайвар горим')
        : t('Dark mode', 'Бараан горим'),
    onPressed: () {
      w.dark = !w.dark;
      w.commit();
    },
    icon: Icon(
      w.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
      color: muted,
      size: 21,
    ),
  );

  // Build visible rows only. A catalog may contain tens of thousands of
  // entries. Keep the filters and mobile search in the same scroll view.
  Widget catalogRows<T>(
    double width,
    Widget header,
    Iterable<T> rows,
    Widget Function(T) buildRow,
  ) {
    final groups = rows.toList(growable: false);
    final mobile = MediaQuery.sizeOf(context).width < 930;
    return WarehousePages<T>(
      w: w,
      id: section.name,
      rows: groups,
      resetKey: (section, query, filter, category, catalogBrand),
      bounded: true,
      scrollController: scroll,
      builder: (page) => ListView.builder(
        controller: scroll,
        padding: EdgeInsets.only(top: mobile ? 15 : 24, bottom: 30),
        itemCount: page.length + 1,
        itemBuilder: (context, index) => Center(
          child: SizedBox(
            width: width,
            child: index == 0
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (mobile) ...[searchBar(true), gap(14)],
                      header,
                    ],
                  )
                : buildRow(page[index - 1]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).width;
    final mobile = screen < 930;
    final sideWidth = _collapsed
        ? 76.0
        : screen < 1150
        ? 204.0
        : 228.0;
    final width = screen - (mobile ? 0 : sideWidth);
    final pad = width < 630
        ? 14.0
        : width < 950
        ? 22.0
        : 30.0;
    final inside = math.min(1350.0, width - 2 * pad);
    Widget body() {
      final page = switch (section) {
        _Page.overview => overview(inside),
        _Page.inventory => inventory(inside),
        _Page.history => w.connected ? serverActivity() : activity(inside),
        _Page.incoming => _IncomingPage(
          w,
          key: ValueKey((w.branch, w.branchIds[w.branch])),
        ),
        _Page.receipts || _Page.transfers => _InvoicesPage(
          key: ValueKey((
            section,
            w.branch,
            w.branchIds[w.branch],
            dispatchOnly,
            negativeOnly,
          )),
          initialPendingOnly: dispatchOnly,
          initialNegative: negativeOnly,
          w: w,
          transfer: section == _Page.transfers,
          openIncoming: () => go(_Page.incoming),
        ),
        _Page.references => _ReferencesPage(
          key: ValueKey((w.branch, w.branchIds[w.branch])),
          w: w,
        ),
        _Page.products => allProducts(inside),
        _Page.locations => locationsPage(),
        _Page.scan => ShelfScanPage(
          key: ValueKey((w.branch, w.branchIds[w.branch])),
          w: w,
        ),
        _Page.planning => _PlanningPage(
          key: ValueKey((w.branch, w.branchIds[w.branch])),
          w: w,
          openItem: (name) {
            go(_Page.inventory);
            search.text = name;
            searchFor(name);
          },
        ),
        _Page.count => StockCountPage(
          key: ValueKey((
            w.branch,
            w.branchIds[w.branch],
            countTarget,
            countVariant,
          )),
          w: w,
          initialId: countTarget,
          initialVariantId: countVariant,
        ),
      };
      if (section == _Page.inventory || section == _Page.products) return page;
      return ListView(
        controller: scroll,
        padding: EdgeInsets.fromLTRB(pad, mobile ? 15 : 24, pad, 30),
        children: [
          Center(
            child: SizedBox(width: inside, child: page),
          ),
        ],
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
          if (mobile) {
            go(_Page.inventory);
          }
          focus.requestFocus();
        },
      },
      child: Scaffold(
        key: scaffold,
        drawer: mobile ? Drawer(width: 248, child: sidebar()) : null,
        body: SafeArea(
          child: Row(
            children: [
              if (!mobile)
                SizedBox(
                  width: sideWidth,
                  child: sidebar(rail: _collapsed),
                ),
              Expanded(
                child: Column(
                  children: [
                    header(mobile, width),
                    if (w.connected && w.remote != null) _SyncNotice(w),
                    if (w.loadFailed || w.saveFailed)
                      Container(
                        color: const Color(0xffffeccd),
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          t(
                            'Storage unavailable. Changes are temporary.',
                            'Хадгалах боломжгүй. Өөрчлөлт түр хадгалагдана.',
                          ),
                        ),
                      ),
                    if (w.connected && w.remote == null)
                      Expanded(child: _LoadingBranch(w))
                    else
                      Expanded(child: body()),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: mobile
            ? NavigationBar(
                height: 65,
                backgroundColor: lightSilver,
                indicatorColor: soft,
                selectedIndex: math.min(4, section.index),
                onDestinationSelected: (idx) {
                  if (idx == 4) {
                    scaffold.currentState?.openDrawer();
                  } else {
                    go(_Page.values[idx]);
                  }
                },
                destinations: [
                  for (final p in _Page.values.take(4))
                    NavigationDestination(
                      icon: Icon(
                        _navigationIcons[p],
                        color: section == p ? indigo : muted,
                      ),
                      label: switch (p) {
                        _Page.overview => t('Overview', 'Тойм'),
                        _Page.inventory => t('Inventory', 'Бараа'),
                        _Page.transfers => t('Transfer', 'Шилжүүлэг'),
                        _ => pageTitle(p),
                      },
                    ),
                  NavigationDestination(
                    icon: const Icon(Icons.more_horiz_rounded),
                    label: t('More', 'Бусад'),
                  ),
                ],
              )
            : null,
      ),
    );
  }
}
