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
};

enum _Filter { all, low, expiry, attention }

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
  _Filter filter = _Filter.all;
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

  Widget sidebar() {
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 21, 0, 10),
      child: Text(
        text.toUpperCase(),
        style: txt(10.5, FontWeight.w700, muted).copyWith(letterSpacing: 1.25),
      ),
    );
    Widget nav(
      IconData icon,
      String name,
      VoidCallback tap, {
      bool active = false,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Material(
        color: active ? soft : Colors.transparent,
        borderRadius: radius(10),
        child: InkWell(
          onTap: tap,
          borderRadius: radius(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Icon(icon, color: active ? indigo : muted, size: 21),
                gap(12),
                Expanded(
                  child: label(
                    name,
                    weight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? indigo : const Color(0xff45546e),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Container(
      decoration: const BoxDecoration(
        color: white,
        border: Border(right: BorderSide(color: line)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(23, 24, 8, 12),
              child: Row(
                children: [
                  const CustomPaint(size: Size.square(39), painter: _Mark()),
                  gap(11),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label('Oyudent', weight: FontWeight.w900, size: 21),
                      Text(
                        'WAREHOUSE   v$demoVersion',
                        style: txt(
                          10,
                          FontWeight.w700,
                          muted,
                        ).copyWith(letterSpacing: .85),
                      ),
                    ],
                  ),
                ],
              ),
            ),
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
                    ),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.fromLTRB(13, 14, 13, 4),
              decoration: BoxDecoration(color: paper, borderRadius: radius(12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.circle,
                        size: 9,
                        color: Color(0xff18ad90),
                      ),
                      gap(8),
                      Expanded(
                        child: label(
                          w.session?.displayName ??
                              t('Demo mode', 'Туршилтын горим'),
                          weight: FontWeight.w700,
                          size: 13,
                        ),
                      ),
                    ],
                  ),
                  if (w.session != null)
                    TextButton.icon(
                      key: const ValueKey('refresh-warehouse'),
                      onPressed: w.onlineBusy ? null : () => w.refreshOnline(),
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: Text(t('Refresh', 'Шинэчлэх')),
                    ),
                  gap(6),
                  label(
                    w.session != null
                        ? t('Online · MNT', 'Онлайн · MNT')
                        : t('Local data only', 'Зөвхөн энэ төхөөрөмжид'),
                    size: 12,
                    color: muted,
                    lines: 2,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const ValueKey('account-action'),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () {
                              if (scaffold.currentState?.isDrawerOpen ??
                                  false) {
                                scaffold.currentState!.closeDrawer();
                              }
                              w.signOut();
                            },
                            icon: Icon(
                              w.session == null
                                  ? Icons.login_rounded
                                  : Icons.logout_rounded,
                              size: 18,
                            ),
                            label: Text(
                              w.session == null
                                  ? t('Sign in', 'Нэвтрэх')
                                  : t('Sign out', 'Гарах'),
                            ),
                          ),
                        ),
                      ),
                      if (!w.connected)
                        IconButton(
                          tooltip: t('Reset demo', 'Дахин эхлэх'),
                          onPressed: reset,
                          icon: const Icon(
                            Icons.restart_alt_rounded,
                            size: 18,
                            color: muted,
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
                    color: white,
                    borderRadius: radius(5),
                  ),
                  child: Text('Ctrl K', style: txt(11, FontWeight.w500, muted)),
                ),
              ),
        fillColor: paper,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        enabledBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: line),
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
        for (final (id, _, name) in options)
          PopupMenuItem(
            key: ValueKey('switch-branch-$id'),
            value: id,
            child: Row(
              children: [
                Icon(
                  Icons.warehouse_outlined,
                  color: id == selectedId ? accent : muted,
                  size: 19,
                ),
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
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .07),
          border: Border.all(color: accent.withValues(alpha: .24)),
          borderRadius: radius(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.warehouse_outlined, size: 19, color: accent),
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
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: white,
        border: Border(bottom: BorderSide(color: line)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: mobile ? 12 : 28,
          vertical: mobile ? 8 : 14,
        ),
        child: Row(
          children: [
            if (mobile)
              IconButton(
                onPressed: () => scaffold.currentState!.openDrawer(),
                icon: const Icon(Icons.menu_rounded),
                tooltip: t('Menu', 'Цэс'),
              ),
            if (!mobile)
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: searchBar(width < 1050),
                  ),
                ),
              ),
            if (!mobile) const SizedBox(width: 20),
            if (mobile) const Spacer(),
            if (!tiny)
              IconButton(
                tooltip: t('Stock alerts', 'Анхаарах бараа'),
                onPressed: () => go(_Page.inventory, _Filter.attention),
                icon: Stack(
                  children: [
                    const Icon(
                      Icons.notifications_none_rounded,
                      size: 24,
                      color: ink,
                    ),
                    if (w.book.items.any(
                      (item) => item.branch == w.branch && flagged(item),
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
                  const Icon(Icons.language, size: 18, color: muted),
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
    final sideWidth = screen < 1150 ? 204.0 : 220.0;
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
          key: ValueKey((section, w.branch, w.branchIds[w.branch])),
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
              if (!mobile) SizedBox(width: sideWidth, child: sidebar()),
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
                backgroundColor: white,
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
