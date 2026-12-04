// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

class MainActivity : ComponentActivity() {
    // A one-shot route requested by an app-icon Quick Action (long-press shortcut).
    // Observable so Compose recomposes when a warm-start shortcut arrives via
    // onNewIntent; consumed (set back to null) once the NavHost has acted on it.
    private var pendingShortcutRoute = mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // FLAG_SECURE: the app displays sensitive scan results (and, on reveal, raw
        // SSNs/cards/secrets). This blocks them from screenshots and from the
        // app-switcher/recents thumbnail. Applied app-wide because every screen can
        // surface sensitive data.
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        enableEdgeToEdge()
        // Purge any scratch copies left by a prior process that was killed before
        // it could clean up (crash / low-memory kill), so no scanned plaintext is
        // present at launch before the user starts a new scan. Must match where
        // SafImporter writes (noBackupFilesDir). SampleDocs is the debug
        // sample-data dir (compiled out of release at its write site).
        runCatching { File(noBackupFilesDir, "scan-import").deleteRecursively() }
        // Same for any photo-OCR scratch dir orphaned by a mid-scan kill (its own
        // finally normally deletes it) — no scanned plaintext text present at launch.
        PhotoScanner.reapScratch(this)
        if (BuildConfig.DEBUG) runCatching { File(cacheDir, "SampleDocs").deleteRecursively() }
        // Anonymous usage telemetry (SPEC §2.14) — dormant unless this build injected
        // an App ID, in which case configure() is the ONLY thing that starts the SDK
        // (the AAR's auto-start provider is removed in the manifest). Must run before
        // any send(); the App.launched signal itself is emitted by ScanViewModel once
        // the engine's validator list and the persisted settings have resolved, since
        // two of its parameters depend on them (see reportAppLaunched).
        Telemetry.configure(this)
        // Publish the app-icon Quick Actions, and pick up a route if we were cold-
        // started by one. onNewIntent handles the warm-start case.
        AppShortcuts.register(this)
        // Only seed from the launch intent on a genuine cold start (not a config-change
        // recreation): the framework re-delivers the original shortcut intent to the
        // recreated Activity, so without this guard a rotation would re-fire the
        // shortcut and navigate again. Strip the extra once read so it can never be
        // re-consumed by a later recreation either.
        if (savedInstanceState == null) {
            pendingShortcutRoute.value = AppShortcuts.routeFrom(intent)
            intent?.removeExtra(AppShortcuts.EXTRA_ROUTE)
        }
        setContent {
            // The ViewModel owns theme + scan settings and persists them; obtaining
            // it at the root lets the theme wrap the whole app and keeps persistence
            // writes on viewModelScope rather than the composition scope.
            val vm: ScanViewModel = viewModel()
            val themeMode by vm.themeMode.collectAsStateWithLifecycle()
            FerretScanTheme(mode = themeMode) {
                Surface(color = MaterialTheme.colorScheme.background) {
                    FerretScanApp(
                        vm = vm,
                        themeMode = themeMode,
                        pendingShortcutRoute = pendingShortcutRoute.value,
                        onShortcutRouteHandled = { pendingShortcutRoute.value = null },
                    )
                }
            }
        }
    }

    // Reap a revealed value left on the clipboard by a clear that never landed — the
    // app was backgrounded when its timer fired, or the process died first.
    //
    // This hook rather than onCreate/onResume, and it is not a stylistic choice:
    // clearing the clipboard requires WINDOW FOCUS on Android 10+
    // (ClipboardService.clearPrimaryClip gates on clipboardAccessAllowed and otherwise
    // silently returns), and focus is exactly what this callback reports. In onCreate
    // the window has none yet, so the clear would no-op and the secret would survive
    // the very sweep meant to remove it. See SecureClipboard's class comment.
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) SecureClipboard.reapIfDue(this)
    }

    // A shortcut tapped while the app is already running (launchMode=singleTop) is
    // delivered here rather than as a fresh onCreate. Update the backing intent and
    // surface the route so the running composition navigates.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        AppShortcuts.routeFrom(intent)?.let { route ->
            pendingShortcutRoute.value = route
            // Strip the token before it becomes the backing intent, so a later
            // config-change recreation re-reads a clean intent (no re-navigation).
            intent.removeExtra(AppShortcuts.EXTRA_ROUTE)
        }
        setIntent(intent)
    }
}

@Composable
fun FerretScanApp(
    vm: ScanViewModel,
    themeMode: ThemeMode,
    // A route requested by an app-icon Quick Action, or null. Consumed once via
    // [onShortcutRouteHandled] after the NavHost acts on it, so it fires exactly once.
    pendingShortcutRoute: String? = null,
    onShortcutRouteHandled: () -> Unit = {},
) {
    val state by vm.state.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()
    val checks by vm.checks.collectAsStateWithLifecycle()
    val insightsRecords by vm.insightsRecords.collectAsStateWithLifecycle()
    val rememberedFolders by vm.rememberedFolders.collectAsStateWithLifecycle()
    val places by vm.places.collectAsStateWithLifecycle()
    val placesReady by vm.placesReady.collectAsStateWithLifecycle()
    val placesIntroSeen by vm.placesIntroSeen.collectAsStateWithLifecycle()

    // One real back stack: system/predictive back pops in-app hierarchy (never
    // exits from a nested screen), each destination keeps its own saved state
    // (filters, search, scroll) while others sit on top, and Back provenance
    // (Dashboard → All Results → back to Dashboard) is simply the stack.
    val navController = rememberNavController()
    val drawerState = rememberDrawerState(DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    // One SnackbarHost at the root: transient outcomes (scan complete, file removed +
    // undo) belong in a snackbar, not a dialog — and it surfaces regardless of which
    // screen the user is on (design guide §3).
    val snackbarHostState = remember { SnackbarHostState() }

    // On first composition, release any standing SAF grant that the user's current
    // opt-in doesn't justify (default off => release all; on => keep only the
    // remembered folder), then re-adopt the remembered folder if opted in so a scan
    // can resume after process death without a re-pick.
    LaunchedEffect(Unit) {
        vm.reconcilePersistedGrants()
        vm.restoreLastTreeIfAvailable(::folderLabel)
    }

    // First launch (#78): "Where should Ferret Scan look?", once, and only when nothing is
    // allowed yet — an upgrade that already scans somewhere is not interrupted. Decided on
    // computed statuses (placesReady), never on the empty list places starts as.
    LaunchedEffect(placesIntroSeen, placesReady) {
        if (placesIntroSeen == false && placesReady) {
            if (PlaceStatusEngine.noneAllowed(places)) {
                navController.navigate(Routes.PLACES_INTRO) { launchSingleTop = true }
            } else {
                vm.markPlacesIntroSeen()
            }
        }
    }

    // A content scan just finished (true→false edge of isDetecting; only a real
    // content scan sets it). Confirm completion no matter where the user is
    // (design guide §2, visibility of status):
    //  - From the FILES list (where a Scan/Rescan is triggered), land them on the
    //    richer Dashboard (dismissible; back → the file list).
    //  - Anywhere else, a snackbar announces it with a "View" action, so the
    //    operation is never silent and we never yank them off the page they chose.
    //  - If the user STOPPED it, the same edge fires but nothing above applies —
    //    see the wasCancelled branch.
    // rememberSaveable, not remember: the scan-completion edge (isDetecting true→false)
    // can land in the exact window of a config-change / process-death recreation. The
    // VM (and its conflated state) survives, so the recreated composition would read
    // isDetecting=false with a fresh wasDetecting=false and miss the edge — dropping
    // both the Dashboard auto-open and the completion snackbar. Persisting the flag
    // lets the recreated effect still see the true→false transition. (A Boolean is
    // Saveable.)
    var wasDetecting by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state.isDetecting) {
        if (wasDetecting && !state.isDetecting && state.wasCancelled) {
            // The user STOPPED this scan, so the same true→false edge fires — but none
            // of the above applies. Never the word "complete", never a clean verdict
            // (the files it never reached are unknown, not clean), and never the
            // auto-navigation: being yanked to a Dashboard is not what "stop" means.
            // The partial findings are kept and still worth offering. (iOS: "Scan
            // stopped. Showing what was found before you stopped it.")
            val msg = if (state.totalFindings > 0) {
                "Scan stopped — showing what was found before you stopped it"
            } else {
                "Scan stopped — no findings so far"
            }
            scope.launch {
                val result = snackbarHostState.showSnackbar(
                    message = msg,
                    actionLabel = if (state.totalFindings > 0) "View" else null,
                    withDismissAction = true,
                    duration = SnackbarDuration.Short,
                )
                if (result == SnackbarResult.ActionPerformed) {
                    navController.navigate(Routes.DASHBOARD) { launchSingleTop = true }
                }
            }
        } else if (wasDetecting && !state.isDetecting && state.hasScanned) {
            if (navController.currentDestination?.route == Routes.FILES) {
                navController.navigate(Routes.DASHBOARD) { launchSingleTop = true }
            } else {
                // A partial scan never announces "no sensitive data found": what it skipped is
                // unknown, not clean (#78). The partial line says what was not read.
                val msg = when {
                    state.totalFindings == 0 && state.isPartial ->
                        "Scan finished — nothing found in what was read. ${state.partialLine}"
                    state.totalFindings == 0 -> "Scan complete — no sensitive data found"
                    else -> "Scan complete — ${pluralize(state.totalFindings, "finding")} in " +
                        pluralize(state.filesWithHits, "file")
                }
                scope.launch {
                    val result = snackbarHostState.showSnackbar(
                        message = msg,
                        actionLabel = if (state.totalFindings > 0) "View" else null,
                        withDismissAction = true,
                        duration = SnackbarDuration.Short,
                    )
                    if (result == SnackbarResult.ActionPerformed) {
                        navController.navigate(Routes.DASHBOARD) { launchSingleTop = true }
                    }
                }
            }
        }
        wasDetecting = state.isDetecting
    }

    // Wipe the scratch mirror whenever the app leaves the foreground, so scanned
    // plaintext never sits on disk while the app is backgrounded. onCleared covers
    // normal VM teardown; this covers backgrounding without destruction.
    //
    // showCover drives a branded privacy cover (see PrivacyCover below) while the
    // app is not RESUMED. FLAG_SECURE already blanks the recents *thumbnail*, but
    // that leaves a bare black frame during the brief inactive transition (the
    // window the OS snapshots); a branded shield reads as intentional protection
    // rather than a glitch. Show on ON_PAUSE (before the switcher snapshot), hide
    // on ON_RESUME (iOS ContentView `obscureContent = phase != .active` parity).
    val lifecycleOwner = LocalLifecycleOwner.current
    var showCover by remember { mutableStateOf(false) }
    // The live All-files-access (Deep scan) grant, as Compose STATE. This must be
    // observable state re-read on ON_RESUME, not a bare DeepScanAccess.isGranted()
    // call in the composable body: the grant is toggled in the *system Settings app*,
    // so when we come back nothing in our own snapshot has changed and a plain call
    // would never be re-evaluated — leaving the UI stuck on the pre-grant value and
    // Quick Scan falling back to a picker forever. Same treatment the notification
    // permission gets below.
    var deepScanGranted by remember { mutableStateOf(DeepScanAccess.isGranted()) }
    val ctx = LocalContext.current
    // Photo-library access, given the same live-grant treatment: it is changed in the system
    // Settings app (or in the OS permission dialog), so nothing in this composition's snapshot
    // moves when the user comes back and a plain call in the body would never be re-evaluated.
    // Hoisted here because Home's device-scan plan and the Settings row both read it.
    var photoAccess by remember { mutableStateOf(PhotoLibraryAccess.current(ctx)) }
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_PAUSE -> showCover = true
                Lifecycle.Event.ON_RESUME -> {
                    showCover = false
                    // Pick up a grant that landed (or was revoked) while we were away.
                    deepScanGranted = DeepScanAccess.isGranted()
                    photoAccess = PhotoLibraryAccess.current(ctx)
                    // Statuses are recomputed on return: access can be revoked, a folder
                    // deleted, or All-files access turned off while the app was away (#78).
                    vm.refreshPlaces()
                }
                Lifecycle.Event.ON_STOP -> vm.onLeavingForeground()
                else -> {}
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // SAF: pick a folder (tree). Take a *standing* (persistable) read grant only
    // when the user opted into remembering the folder; otherwise the transient
    // grant the picker already returned is enough to scan this session and no
    // access survives process death — the privacy-first default.

    // Move from the landing to the file list. Popping up to LANDING (and not
    // re-adding it) keeps the back stack a clean LANDING → FILES, so a second folder
    // pick doesn't stack multiple FILES entries and Back from the list returns to the
    // overview. Idempotent when already on FILES (launchSingleTop).
    fun openFiles() {
        navController.navigate(Routes.FILES) {
            popUpTo(Routes.LANDING)
            launchSingleTop = true
        }
    }

    val treePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree()
    ) { uri ->
        uri ?: return@rememberLauncherForActivityResult
        if (settings.rememberLastFolder) {
            runCatching {
                ctx.contentResolver.takePersistableUriPermission(
                    uri, Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            }
        }
        vm.selectTree(uri, folderLabel(uri))
        // A folder was just picked → show its file list.
        openFiles()
    }

    // Set when the request comes from Home's device-scan card, which has nothing to scan yet:
    // the grant is the setup, so it is followed straight by the scan. Set only there — the
    // Settings row's "Allow" grants access and stays put.
    var scanAfterPhotoGrant by remember { mutableStateOf(false) }
    val photoPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) {
        // Re-read rather than trusting the result map: on Android 14 the user's "Select photos"
        // choice grants READ_MEDIA_VISUAL_USER_SELECTED and the map reports READ_MEDIA_IMAGES
        // as denied, which read naively looks like a refusal. current() applies the same
        // three-way rule everywhere.
        photoAccess = PhotoLibraryAccess.current(ctx)
        if (scanAfterPhotoGrant) {
            scanAfterPhotoGrant = false
            // Declined (or declined before, so Android showed no dialog at all): the folder
            // picker is the remaining way to give the scan something to read.
            if (photoAccess != PhotoAccess.NONE) vm.scanDevice() else treePicker.launch(null)
        }
    }
    fun requestPhotoAccess(thenScan: Boolean) {
        scanAfterPhotoGrant = thenScan
        photoPermissionLauncher.launch(
            PhotoLibraryAccess.permissionsFor(Build.VERSION.SDK_INT).toTypedArray(),
        )
    }

    // ---- Places (#78): each place's one action, and "Allow everything" ----

    // "Allow everything" walks the places not yet allowed one at a time; each launcher's result
    // continues the walk. Downloads is last (its door is a system page with no result).
    var allowQueue by remember { mutableStateOf<List<ScanPlace>>(emptyList()) }
    // The folder an Allow again re-picks, so the broken entry is replaced rather than kept.
    var replacingTree by remember { mutableStateOf<String?>(null) }
    // Set below, once onPlaceAction exists; the launchers call through it.
    var continueAllowQueue by remember { mutableStateOf({}) }
    val placePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree()
    ) { uri ->
        if (uri != null) vm.allowFolder(uri, replacing = replacingTree)
        replacingTree = null
        continueAllowQueue()
    }
    val placePhotoLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) {
        photoAccess = PhotoLibraryAccess.current(ctx)
        vm.refreshPlaces()
        continueAllowQueue()
    }
    val photosRequested by vm.photosRequested.collectAsStateWithLifecycle()
    val activity = ctx as? androidx.activity.ComponentActivity
    fun onPlaceAction(place: ScanPlace) {
        when (place.action) {
            PlaceAction.PICK_FOLDER, PlaceAction.PICK_AGAIN -> {
                replacingTree = place.treeUri.takeIf { place.action == PlaceAction.PICK_AGAIN }
                // Opened AT the place's folder; the user confirms with "Use this folder".
                placePicker.launch(place.kind.docId?.let { primaryDocumentUri(it) })
            }
            PlaceAction.REQUEST_PHOTOS -> {
                val perms = PhotoLibraryAccess.permissionsFor(Build.VERSION.SDK_INT)
                // After a second refusal Android shows no dialog at all, and a request returns
                // at once: the honest door is then the app's permission page.
                val dialogGone = photosRequested &&
                    perms.none { activity?.shouldShowRequestPermissionRationale(it) == true }
                if (dialogGone) {
                    openAppPermissionSettings(ctx)
                } else {
                    vm.notePhotosRequested()
                    placePhotoLauncher.launch(perms.toTypedArray())
                }
            }
            PlaceAction.ALL_FILES_SETTINGS, PlaceAction.ALL_FILES_SETTINGS_AGAIN -> {
                // Downloads' only door. Opting in here is what the place's Allow means; the
                // status follows the OS toggle when the user comes back (ON_RESUME).
                vm.updateSettings { it.copy(deepScanEnabled = true) }
                openAllFilesAccessSettings(ctx)
            }
            PlaceAction.APP_SETTINGS -> openAppPermissionSettings(ctx)
            PlaceAction.REMOVE -> place.treeUri?.let { vm.forgetFolder(it) }
            PlaceAction.NONE -> {}
        }
    }
    continueAllowQueue = {
        allowQueue.firstOrNull()?.let { next ->
            allowQueue = allowQueue.drop(1)
            onPlaceAction(next)
        }
    }
    fun startAllowEverything() {
        allowQueue = PlaceStatusEngine.allowEverythingQueue(places)
        continueAllowQueue()
    }

    // Run a Quick-Scan preset (Downloads / Camera). The VM decides the door: with
    // Deep scan opted-in AND All-files access granted, scan the whole real folder in
    // place; otherwise open the SAF picker seeded at that location (the default, no
    // permission — the picker's input Uri IS its EXTRA_INITIAL_URI hint). Deep scan
    // lands the user straight on the Dashboard once the content scan completes (the
    // same true→false isDetecting edge the folder flow uses). When the OS blocks a
    // tree grant on the tapped location's root (Downloads) and Deep scan isn't active,
    // NeedsDeepScan lands in deepScanPrompt and we explain instead of opening a picker
    // the OS will refuse.
    var deepScanPrompt by remember { mutableStateOf<QuickScanResolution.NeedsDeepScan?>(null) }

    fun runPreset(preset: QuickScanPreset) {
        scope.launch {
            when (val res = vm.resolveQuickScan(preset)) {
                is QuickScanResolution.DeepScan -> {
                    vm.selectDirectPath(res.path, res.label, thenScanContents = true)
                    openFiles()
                }
                is QuickScanResolution.PickTree -> treePicker.launch(res.initialUri)
                // Whole-folder needs Deep scan here; explain, then let the user choose.
                is QuickScanResolution.NeedsDeepScan -> deepScanPrompt = res
            }
        }
    }

    // Re-find (and rescan if results are already shown) after a settings change.
    fun rescanForSettings() {
        vm.reload(thenScanContents = state.hasScanned)
    }

    /** Navigate to a top-level (drawer) destination: back always returns to the landing. */
    fun navigateTopLevel(route: String) {
        navController.navigate(route) {
            popUpTo(Routes.LANDING)
            launchSingleTop = true
        }
    }

    /** Push a detail-style route once — a rapid double-tap must not stack two copies. */
    fun push(route: String) {
        navController.navigate(route) { launchSingleTop = true }
    }

    // Act on an app-icon Quick Action exactly once. Cold-start delivers the route via
    // onCreate; warm-start (app already running) via onNewIntent — both feed the same
    // observable, so keying on its value covers both. "scan" opens the SAF folder
    // picker (there is no scan *route* — the picker is a Compose-hoisted launcher);
    // the others navigate to their top-level destination. Consumed immediately so
    // returning from the picked screen doesn't re-trigger, and a config change that
    // re-runs the effect after consumption is a no-op (route is null).
    LaunchedEffect(pendingShortcutRoute) {
        when (val route = pendingShortcutRoute) {
            null -> {}
            AppShortcuts.ROUTE_SCAN -> {
                onShortcutRouteHandled()
                treePicker.launch(null)
            }
            else -> {
                onShortcutRouteHandled()
                navigateTopLevel(route)
            }
        }
    }

    // What the current scan covers (detectors enabled, bands reported) — shared by every
    // surface that shows a verdict, so caveats stay consistent.
    val coverage = CoverageInfo(
        enabledDetectors = checks.checks.count { settings.isEnabled(it) },
        totalDetectors = checks.checks.size,
        sensitivity = settings.sensitivity,
    )

    // The drawer wraps the whole NavHost so global navigation is genuinely global:
    // reachable by edge swipe from every destination, not just HOME. A Box layers
    // the branded privacy cover above everything (drawer included) while the app is
    // not in the foreground.
    Box(Modifier.fillMaxSize()) {
    ModalNavigationDrawer(
        drawerState = drawerState,
        drawerContent = {
            AppDrawer(
                hasFolder = state.hasFolder,
                hasScanned = state.hasScanned,
                hasSkipped = state.skipped > 0,
                skippedCount = state.skipped,
                onHome = { scope.launch { drawerState.close() }; navigateTopLevel(Routes.LANDING) },
                onFiles = { scope.launch { drawerState.close() }; openFiles() },
                onDashboard = { scope.launch { drawerState.close() }; navigateTopLevel(Routes.DASHBOARD) },
                onAllResults = {
                    scope.launch { drawerState.close() }
                    navController.navigate(Routes.results()) { popUpTo(Routes.LANDING); launchSingleTop = true }
                },
                onInsights = { scope.launch { drawerState.close() }; navigateTopLevel(Routes.INSIGHTS) },
                onChooseFolder = { scope.launch { drawerState.close() }; treePicker.launch(null) },
                onSettings = { scope.launch { drawerState.close() }; navigateTopLevel(Routes.SETTINGS) },
                onSkipped = { scope.launch { drawerState.close() }; navigateTopLevel(Routes.SKIPPED) },
            )
        },
    ) {
      // A transparent root Scaffold hosts the single SnackbarHost above the whole
      // NavHost; each destination keeps its own inner Scaffold (top bar, content).
      Scaffold(
          snackbarHost = { SnackbarHost(snackbarHostState) },
          containerColor = Color.Transparent,
      ) { _ ->
        NavHost(
            navController = navController,
            startDestination = Routes.LANDING,
            // Directional push/pop motion so the hierarchy reads spatially — a push
            // slides in from the end, back slides it away toward the end (iOS gives
            // every push a slide + parallax; navigation-compose defaults to only a 7%
            // fade). One coherent default beats per-destination overrides here.
            enterTransition = { slideIntoContainer(SlideDirection.Start, tween(300)) },
            exitTransition = { slideOutOfContainer(SlideDirection.Start, tween(300)) },
            popEnterTransition = { slideIntoContainer(SlideDirection.End, tween(300)) },
            popExitTransition = { slideOutOfContainer(SlideDirection.End, tween(300)) },
        ) {
            composable(Routes.LANDING) {
                // Deep scan is "active" only when the user opted in AND the OS grant is
                // held — then preset tiles scan whole folders. Reads the hoisted
                // deepScanGranted STATE (refreshed on ON_RESUME) rather than calling
                // isGranted() here: the grant changes in the system Settings app, which
                // triggers no recomposition of its own, so an inline call would show a
                // stale value after the user returns. Drives the tile subtitle only;
                // actual scan behavior always re-checks via vm.resolveQuickScan().
                val deepScanActive = settings.deepScanEnabled && deepScanGranted
                HomeLandingScreen(
                    records = insightsRecords,
                    // state, not settings: the Dashboard filters through state.sensitivity, and
                    // Home must not disagree with it about the same scan.
                    sensitivity = state.sensitivity,
                    onOpenDrawer = { scope.launch { drawerState.open() } },
                    // Launch pad → SAF folder picker. selectTree navigates to the file
                    // list once the folder resolves (see treePicker below).
                    onScanFolder = { treePicker.launch(null) },
                    onScanPreset = { runPreset(it) },
                    deepScanActive = deepScanActive,
                    // Recomputed when the grant changes (deepScanActive is live state re-read
                    // on ON_RESUME, since the grant is toggled in the system Settings app).
                    deviceScanPlan = remember(
                        deepScanActive, state.hasFolder, state.folderName, photoAccess, rememberedFolders,
                        places,
                    ) {
                        // A place needing attention is skipped by the scan, so the card does not
                        // claim it: its amber banner above says why and offers the fix (#78).
                        val broken = places.filter { it.status.needsAttention }.mapNotNull { it.treeUri }
                        DeviceScanPlanner.plan(
                            deepScanGranted = deepScanActive,
                            directPathFor = { it.directPath() },
                            // From the VM's actual sources, not state.folderName: a device
                            // session's label is not a folder. Re-read whenever the keys move.
                            rememberedTrees = vm.deviceTrees().filterNot { it.uri in broken },
                            photoAccess = photoAccess,
                        )
                    },
                    isScanning = state.isScanning || state.isDetecting,
                    scanProgressLabel = state.photoProgress?.label,
                    // Nothing to scan yet: the places list, where each place is one tap (iOS's
                    // device scan card does the same, #78).
                    onSetUpDevice = { navController.navigate(Routes.PLACES) { launchSingleTop = true } },
                    places = places,
                    onPlaceAction = { onPlaceAction(it) },
                    onManagePlaces = { navController.navigate(Routes.PLACES) { launchSingleTop = true } },
                    onScanDevice = { vm.scanDevice() },
                    onCancelScan = { vm.cancelScan() },
                    // Photo/OCR scan (backlog #14): pick images, OCR on-device, scan.
                    onScanPhotos = { push(Routes.PHOTOS) },
                    onOpenSettings = { navigateTopLevel(Routes.SETTINGS) },
                    // A recent-scan card opens that scan's persisted detail (same
                    // destination the Insights history uses).
                    onOpenScanDetail = { push(Routes.insightsDetail(it.id)) },
                    onOpenInsights = { navigateTopLevel(Routes.INSIGHTS) },
                    onLoadSample = if (BuildConfig.DEBUG) {
                        { vm.selectSampleFolder(SampleData.write(ctx), "Sample data"); openFiles() }
                    } else null,
                )
            }

            composable(Routes.FILES) {
                HomeScreen(
                    state = state,
                    onOpenDrawer = { scope.launch { drawerState.open() } },
                    onChooseFolder = { treePicker.launch(null) },
                    onLoadSample = if (BuildConfig.DEBUG) {
                        { vm.selectSampleFolder(SampleData.write(ctx), "Sample data") }
                    } else null,
                    coverage = coverage,
                    onScan = { vm.scanContents() },
                    onCancel = { vm.cancelScan() },
                    onRefresh = { vm.refresh() },
                    onDismissDelta = { vm.clearDelta() },
                    onViewAll = { push(Routes.results()) },
                    onOpenFile = { push(Routes.file(it)) },
                    onShowSkipped = { push(Routes.SKIPPED) },
                    // Act-then-undo (design guide §3): remove immediately, offer Undo.
                    // Only the app's session copy is affected — never the original.
                    onRemove = { doc ->
                        val removed = vm.delete(listOf(doc))
                        scope.launch {
                            val result = snackbarHostState.showSnackbar(
                                message = "Removed “${doc.name}”",
                                actionLabel = "Undo",
                                withDismissAction = true,
                                duration = SnackbarDuration.Short,
                            )
                            if (result == SnackbarResult.ActionPerformed) vm.restore(removed)
                        }
                    },
                )
            }

            composable(Routes.SETTINGS) {
                // Snapshot the scan-affecting settings on entry; leaving Settings
                // (top-bar arrow OR system back) re-finds/re-scans ONLY when one of
                // them actually changed — merely opening Settings and backing out must
                // not trigger heavy I/O (audit B4). The sensitivity level is display-time
                // and rememberLastFolder is not scan-affecting, so neither counts.
                val entrySettings = remember { settings }
                val leave = {
                    navController.popBackStack()
                    val scanAffectingChanged =
                        settings.recursive != entrySettings.recursive ||
                            settings.includeHidden != entrySettings.includeHidden ||
                            settings.disabledChecks != entrySettings.disabledChecks
                    if (scanAffectingChanged) rescanForSettings()
                }
                // BackHandler routes the system gesture through the same exit path as
                // the arrow. Disabled while the drawer is open so back still closes
                // the drawer first (its own handler wins).
                BackHandler(enabled = !drawerState.isOpen) { leave() }
                // NOTE: the Deep-scan row reads the hoisted `deepScanGranted` state
                // (declared with the lifecycle observer above, refreshed on ON_RESUME).
                // There used to be a local `val deepScanGranted = isGranted()` here; it
                // shadowed that state and, because the grant is made in another app, was
                // never re-evaluated — so the row stayed on "not granted yet" even after
                // the user really granted it. Don't reintroduce a direct call here.

                // Track notification permission so the reminder row can show whether an
                // enabled reminder can actually fire. Re-read on every ON_RESUME so
                // returning from the system notification-settings screen (pre-13, or a
                // permanently-denied 13+ user who grants it manually) refreshes the row
                // without a restart — the same live-grant treatment as deepScanGranted.
                var notificationsAllowed by remember { mutableStateOf(ScanReminder.canPostNotifications(ctx)) }
                val settingsLifecycle = LocalLifecycleOwner.current
                DisposableEffect(settingsLifecycle) {
                    val obs = LifecycleEventObserver { _, event ->
                        if (event == Lifecycle.Event.ON_RESUME) {
                            val nowAllowed = ScanReminder.canPostNotifications(ctx)
                            // A grant that landed while we were away lets an enabled
                            // reminder finally schedule; REPLACE makes this idempotent.
                            if (nowAllowed && !notificationsAllowed) vm.rescheduleReminder()
                            notificationsAllowed = nowAllowed
                        }
                    }
                    settingsLifecycle.lifecycle.addObserver(obs)
                    onDispose { settingsLifecycle.lifecycle.removeObserver(obs) }
                }
                val notifPermissionLauncher = rememberLauncherForActivityResult(
                    ActivityResultContracts.RequestPermission()
                ) { granted ->
                    notificationsAllowed = granted
                    // Grant just landed → schedule the (already-enabled) reminder so it
                    // can post. REPLACE means a re-request is harmless.
                    if (granted) vm.rescheduleReminder()
                }
                // Photo-library access, given the same live-grant treatment: it is changed in
                // the system Settings app (or in the OS permission dialog), so nothing in this
                // composition's snapshot moves when the user comes back and a plain call in the
                // body would never be re-evaluated — leaving the row stuck on the pre-grant
                // value, which is the bug deepScanGranted's comment already describes.
                // Photo access is the hoisted `photoAccess` state (re-read on ON_RESUME and
                // after the permission dialog), shared with Home's device-scan plan.
                // The on-device-AI device capability, resolved OFF the main thread (the
                // ML Kit status check is a suspend call) and refreshed when returning
                // from the model-setup flow. Starts "checking"; on the >99% of devices
                // without on-device AI it resolves to unavailable and the row says so.
                var aiCapability by remember { mutableStateOf(AICapability.UNAVAILABLE_OTHER) }
                var aiRefresh by remember { mutableStateOf(0) }
                LaunchedEffect(aiRefresh) {
                    aiCapability = withContext(kotlinx.coroutines.Dispatchers.IO) {
                        AIVerifier.capability(ctx)
                    }
                }
                SettingsScreen(
                    settings = settings,
                    availableChecks = checks.checks,
                    themeMode = themeMode,
                    deepScanSupported = DeepScanAccess.isSupported,
                    deepScanGranted = deepScanGranted,
                    onRequestDeepScanAccess = { openAllFilesAccessSettings(ctx) },
                    notificationsAllowed = notificationsAllowed,
                    onRequestNotificationPermission = {
                        // On 13+ ask via the system dialog; on ≤12 there is no runtime
                        // permission, so route to the app's notification settings for
                        // the case where the user disabled them there.
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            notifPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                        } else {
                            openAppNotificationSettings(ctx)
                        }
                    },
                    photoAccess = photoAccess,
                    onRequestPhotoAccess = { requestPhotoAccess(thenScan = false) },
                    places = places,
                    onPlaceAction = { onPlaceAction(it) },
                    onAddFolder = { placePicker.launch(null) },
                    // Once a decision is recorded Android will not show the dialog again, so
                    // "Change" has to go to the OS page — an in-app request there would be a
                    // button that silently does nothing.
                    onManagePhotoAccess = { openAppPermissionSettings(ctx) },
                    aiCapability = aiCapability,
                    onSetUpAi = {
                        // Explicit, user-initiated one-time model provisioning (the OS
                        // performs the download; the app sends nothing). Refresh the
                        // capability when it finishes so the row updates in place.
                        scope.launch {
                            snackbarHostState.showSnackbar("Setting up on-device AI…")
                            val ok = withContext(kotlinx.coroutines.Dispatchers.IO) {
                                OnDeviceVerifier.download(ctx)
                            }
                            aiRefresh++
                            snackbarHostState.showSnackbar(
                                if (ok) "On-device AI is ready." else "On-device AI setup didn't complete.")
                        }
                    },
                    onThemeModeChange = vm::setThemeMode,
                    onChange = { next -> vm.updateSettings { next } },
                    onShare = { shareApp(ctx) },
                    onBack = { leave() },
                )
            }

            composable(Routes.SKIPPED) {
                SkippedFilesScreen(state.skippedFiles) { navController.popBackStack() }
            }

            composable(Routes.DASHBOARD) {
                DashboardScreen(
                    state = state,
                    coverage = coverage,
                    // Every clickable element deep-links into All Results with the
                    // right mode + filter carried as route arguments.
                    onOpenResults = { f -> push(Routes.results(f)) },
                    onExportMessage = { msg -> scope.launch { snackbarHostState.showSnackbar(msg) } },
                    onReset = {
                        // Reset drops the folder selection; return to the landing (the
                        // base of the stack) rather than the now-folderless file list.
                        vm.resetScan()
                        navController.popBackStack(Routes.LANDING, inclusive = false)
                    },
                    onBack = { navController.popBackStack() },
                )
            }

            composable(Routes.INSIGHTS) {
                InsightsScreen(
                    records = insightsRecords,
                    sensitivity = state.sensitivity,
                    onSelect = { push(Routes.insightsDetail(it.id)) },
                    onReset = { vm.resetInsights() },
                    onBack = { navController.popBackStack() },
                )
            }

            composable(Routes.PLACES) {
                PlacesScreen(
                    places = places, intro = false,
                    onAction = { onPlaceAction(it) },
                    onAddFolder = { placePicker.launch(null) },
                    onAllowEverything = { startAllowEverything() },
                    onDone = { navController.popBackStack() },
                )
            }
            composable(Routes.PLACES_INTRO) {
                // Leaving by Back counts as Skip: the list is offered once, never forced.
                BackHandler {
                    vm.markPlacesIntroSeen()
                    navController.popBackStack()
                }
                PlacesScreen(
                    places = places, intro = true,
                    onAction = { onPlaceAction(it) },
                    onAddFolder = { placePicker.launch(null) },
                    onAllowEverything = { startAllowEverything() },
                    onDone = {
                        vm.markPlacesIntroSeen()
                        navController.popBackStack()
                    },
                )
            }

            composable(Routes.PHOTOS) {
                PhotoScanScreen(
                    checks = settings.checksFor(checks.checks),
                    sensitivity = settings.sensitivity,
                    clipboardClearSeconds = settings.clipboardClearSeconds,
                    // Same guard as folder scans: every detector off ⇒ engine would
                    // "run all", so refuse instead of showing a misleading result.
                    allDetectorsDisabled = settings.allDetectorsDisabled(checks.checks),
                    aiSecondOpinionEnabled = settings.aiSecondOpinionEnabled,
                    onScanStarted = { vm.notePhotoScanStarted() },
                    onScanRecorded = { findingsByPath, scanned ->
                        vm.recordPhotoScan(findingsByPath, scanned)
                    },
                    onBack = { navController.popBackStack() },
                )
            }

            composable(Routes.INSIGHTS_DETAIL_PATTERN, Routes.insightsDetailArgs) { entry ->
                val recordId = entry.arguments?.getString("recordId")
                val record = insightsRecords.firstOrNull { it.id == recordId }
                if (record == null) {
                    // History was reset (or a stale restored route): nothing to show.
                    LaunchedEffect(Unit) { navController.popBackStack() }
                } else {
                    ScanRecordDetailScreen(record, state.sensitivity) { navController.popBackStack() }
                }
            }

            composable(Routes.RESULTS_PATTERN, Routes.resultsArgs) { entry ->
                AllFindingsScreen(
                    state = state,
                    coverage = coverage,
                    initialFilter = Routes.filterFrom(entry),
                    onOpen = { path, focus -> push(Routes.file(path, focus)) },
                    onExportMessage = { msg -> scope.launch { snackbarHostState.showSnackbar(msg) } },
                    onBack = { navController.popBackStack() },
                )
            }

            composable(Routes.FILE_PATTERN, Routes.fileArgs) { entry ->
                val path = entry.arguments?.getString("path").orEmpty()
                val focus = entry.arguments?.getString("focus")
                FileDetailDestination(
                    path = path,
                    focusFindingId = focus,
                    state = state,
                    vm = vm,
                    onBack = { navController.popBackStack() },
                )
            }
        }
      }
    }
        // Branded privacy cover: obscures sensitive content in the brief inactive
        // transition the app-switcher snapshots (FLAG_SECURE blanks the thumbnail
        // itself, but the transition frame is otherwise an unbranded black flash).
        PrivacyCover(visible = showCover)
    }

    // Android forbids a SAF tree grant on the tapped location's root (Downloads), and
    // Deep scan isn't active — so the whole folder is unreachable through the picker.
    // Rather than open a picker whose "Use this folder" the OS will reject, name the
    // platform limit and offer the two real doors: opt into Deep scan, or scan a
    // subfolder. The permission trade-off is stated plainly (this is the app's one
    // broad permission) and reassures that files are only ever read.
    deepScanPrompt?.let { prompt ->
        AlertDialog(
            onDismissRequest = { deepScanPrompt = null },
            title = { Text("Scan all of ${prompt.label}?") },
            text = {
                // The middle paragraph differs by whether the opt-in is already on:
                // telling a user to "turn on Deep scan" when they just did (and only
                // the OS grant is missing) would send them hunting for the wrong switch.
                val nextStep = if (prompt.optedInButNotGranted) {
                    "Deep scan is on, but Android hasn’t granted All-files access yet. " +
                        "Grant it to read all of ${prompt.label}, or pick a subfolder instead."
                } else {
                    "Turn on Deep scan to read all of ${prompt.label}, or pick a " +
                        "subfolder instead."
                }
                Text(
                    "Android doesn’t let apps be granted the ${prompt.label} folder " +
                        "through the file picker.\n\n" + nextStep +
                        "\n\nFiles are only ever read, never changed."
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    // Record the opt-in (so returning from the system screen resolves
                    // to a Deep scan) and send the user there to grant it. The live
                    // ON_RESUME re-read picks the grant up when they come back.
                    vm.updateSettings { it.copy(deepScanEnabled = true) }
                    deepScanPrompt = null
                    openAllFilesAccessSettings(ctx)
                }) {
                    Text(if (prompt.optedInButNotGranted) "Grant access" else "Turn on Deep scan")
                }
            },
            dismissButton = {
                Row {
                    TextButton(onClick = { deepScanPrompt = null }) { Text("Cancel") }
                    // The picker still works for a SUBfolder of Downloads — the OS only
                    // blocks the root — so keep that as a no-permission escape hatch.
                    TextButton(onClick = {
                        val uri = prompt.initialUri
                        deepScanPrompt = null
                        treePicker.launch(uri)
                    }) { Text("Pick subfolder") }
                }
            },
        )
    }

    state.errorMessage?.let { msg ->
        AlertDialog(
            onDismissRequest = { vm.clearError() },
            title = { Text("Couldn't complete that") },
            text = {
                // Error copy names the thing that failed and suggests the next step
                // (the messages the VM emits are written as actionable sentences);
                // append generic guidance only when the message carries none.
                val guidance = if (msg.endsWith(".") && (msg.contains("try", ignoreCase = true) ||
                        msg.contains("Enable", ignoreCase = true))) "" else
                    "\n\nCheck that the folder is still available, then try again."
                Text(msg + guidance)
            },
            confirmButton = { TextButton(onClick = { vm.clearError() }) { Text("OK") } },
        )
    }
}

/**
 * A full-screen branded cover shown while the app is not in the foreground, so the
 * app-switcher snapshot (and any onlooker during the inactive transition) sees the
 * Ferret Scan shield on an opaque background instead of sensitive scan results.
 * FLAG_SECURE already blanks the recents thumbnail; this makes the brief transition
 * frame read as deliberate protection. Mirrors iOS `ContentView`'s `obscureContent`
 * shield overlay (opaque background + centered shield, 200ms fade).
 *
 * Decorative: the cover only appears when the app is leaving/entering the
 * foreground, so it carries no interactive semantics.
 */
@Composable
private fun PrivacyCover(visible: Boolean) {
    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(tween(200)),
        exit = fadeOut(tween(200)),
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .background(MaterialTheme.colorScheme.background),
            contentAlignment = Alignment.Center,
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(
                    Icons.Default.Shield,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(56.dp),
                )
                Spacer(Modifier.height(12.dp))
                Text(
                    "Ferret Scan",
                    style = MaterialTheme.typography.titleMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/**
 * The file-detail destination: shows the findings for [path], the "Scan now"
 * affordance when the file hasn't been content-scanned yet, or leaves if the path
 * can't resolve (e.g. a route restored after process death with no session, or a
 * document removed from the scan) — stale navigation state must never render a
 * dead screen or steer the app.
 */
@Composable
private fun FileDetailDestination(
    path: String,
    focusFindingId: String?,
    state: ScanUiState,
    vm: ScanViewModel,
    onBack: () -> Unit,
) {
    val settings by vm.settings.collectAsStateWithLifecycle()
    val findings = state.visibleFindingsByPath[path]
    val doc = state.documents.firstOrNull { it.path == path }
    // Resolve AI availability off the main thread (the ML Kit status check suspends);
    // gate the affordance on it AND the user setting. Unavailable on the vast majority.
    val ctx = LocalContext.current
    var aiAvailable by remember { mutableStateOf(false) }
    LaunchedEffect(settings.aiSecondOpinionEnabled) {
        aiAvailable = settings.aiSecondOpinionEnabled &&
            withContext(kotlinx.coroutines.Dispatchers.IO) { AIVerifier.capability(ctx).isAvailable }
    }
    when {
        findings != null -> FileFindingsScreen(
            file = findings,
            focusFindingId = focusFindingId,
            isRevealing = state.isRevealing(path),
            // state, not settings: `findings` above was filtered by state.sensitivity, so
            // reading the level from anywhere else could label a filtered file with a
            // different level's wording during the DataStore load window.
            sensitivity = state.sensitivity,
            clipboardClearSeconds = settings.clipboardClearSeconds,
            onReveal = { vm.revealValues(path) },
            onHide = { vm.maskValues(path) },
            // Re-mask BEFORE popping (the screen's onDispose also re-masks, as does
            // system back via that onDispose — raw values never outlive the screen).
            onBack = { vm.maskValues(path); onBack() },
            aiAvailable = aiAvailable,
            aiVerdicts = state.aiVerdicts,
            aiUnchecked = state.aiUnchecked,
            verifyingAi = path in state.verifyingAiPaths,
            onVerifyAi = { ids -> vm.verifyWithAI(path, ids) },
            onUndoAiVerdict = { id -> vm.clearAiVerdict(id) },
        )
        doc != null -> NotYetScannedScreen(
            name = doc.name,
            fileCount = state.documents.size,
            isScanning = state.isDetecting,
            onScan = { vm.scanContents() },
            onBack = onBack,
        )
        else -> {
            // Unresolvable path. During ANY active scan the document may appear
            // momentarily (reload rebuilds the documents list from empty, so a
            // "Scan now" from this very screen briefly resolves neither branch) —
            // wait it out behind a spinner. Only when no work is in flight do we
            // pop rather than strand the user (e.g. a route restored after process
            // death with no session).
            LaunchedEffect(state.isScanning, state.isDetecting, state.hasFolder) {
                if (!state.isScanning && !state.isDetecting) onBack()
            }
            Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        }
    }
}

/**
 * HOME: the folder/document list with the scan bar. Its list-organizing state
 * (group/sort/search) lives here — per-destination saved state means it survives
 * rotation, process death, and time spent on other screens without global vars.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HomeScreen(
    state: ScanUiState,
    coverage: CoverageInfo,
    onOpenDrawer: () -> Unit,
    onChooseFolder: () -> Unit,
    onLoadSample: (() -> Unit)?,
    onScan: () -> Unit,
    onCancel: () -> Unit,
    onRefresh: () -> Unit,
    onDismissDelta: () -> Unit,
    onViewAll: () -> Unit,
    onOpenFile: (String) -> Unit,
    onShowSkipped: () -> Unit,
    onRemove: (FoundDocument) -> Unit,
) {
    // Large-folder ergonomics: how the document list is grouped/sorted/searched.
    var docGroup by rememberSaveable { mutableStateOf(DocGroupMode.NONE) }
    var docSort by rememberSaveable { mutableStateOf(DocSortMode.NAME) }
    var docSearch by rememberSaveable { mutableStateOf("") }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Ferret Scan") },
                navigationIcon = {
                    IconButton(onClick = onOpenDrawer) {
                        Icon(Icons.Default.Menu, contentDescription = "Menu")
                    }
                },
                actions = {
                    // Group/sort control appears once there are documents to organize.
                    if (state.hasFolder && state.documents.isNotEmpty()) {
                        DocumentOrganizeMenu(
                            group = docGroup,
                            sort = docSort,
                            hasScanned = state.hasScanned,
                            onGroup = { docGroup = it },
                            onSort = { docSort = it },
                        )
                    }
                    IconButton(onClick = onChooseFolder) {
                        Icon(Icons.Default.CreateNewFolder, contentDescription = "Choose folder")
                    }
                },
            )
        },
        bottomBar = {
            ScanBar(
                state = state,
                coverage = coverage,
                onScan = onScan,
                onCancel = onCancel,
                onViewAll = onViewAll,
            )
        },
    ) { padding ->
        Box(Modifier.padding(padding).fillMaxSize()) {
            when {
                !state.hasFolder -> EmptyState(
                    onChoose = onChooseFolder,
                    onLoadSample = onLoadSample,
                )
                else -> DocumentList(
                    state = state,
                    group = docGroup,
                    sort = docSort,
                    search = docSearch,
                    canRefresh = state.canRefresh,
                    onSearch = { docSearch = it },
                    onRefresh = onRefresh,
                    onDismissDelta = onDismissDelta,
                    onOpen = { onOpenFile(it.path) },
                    onShowSkipped = onShowSkipped,
                    onRemove = onRemove,
                )
            }
        }
    }
}

/**
 * Open the system screen where the user grants this app All-files access
 * (`MANAGE_EXTERNAL_STORAGE`) for Deep scan. Prefers the app-scoped screen
 * (`ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION`, deep-linked to our package) and
 * falls back to the general list screen, then to app details — so a device/OEM that
 * lacks the specific action still lands the user somewhere they can grant it. No-op
 * below API 30 (the caller only shows the row when [DeepScanAccess.isSupported]).
 */
private fun openAllFilesAccessSettings(ctx: android.content.Context) {
    if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.R) return
    val pkgUri = Uri.fromParts("package", ctx.packageName, null)
    val intents = listOf(
        Intent(android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, pkgUri),
        Intent(android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
        Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri),
    )
    for (intent in intents) {
        // From a non-Activity context the flag is required; harmless from an Activity.
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (runCatching { ctx.startActivity(intent); true }.getOrDefault(false)) return
    }
}

/**
 * Open this app's system permission screen, where photo access can be changed.
 *
 * Android will not show the runtime dialog again once a decision has been recorded, so this is
 * the only route for a user who wants to widen or narrow an existing choice — an in-app request
 * would be a button that silently does nothing. Same shape as
 * [openAllFilesAccessSettings]: try the most specific screen first, fall back to app details, and
 * never throw if a device or OEM lacks either.
 */
private fun openAppPermissionSettings(ctx: android.content.Context) {
    val pkgUri = Uri.fromParts("package", ctx.packageName, null)
    val intents = listOf(
        // App details is the reliable destination on every level: it carries the Permissions
        // entry, and there is no public action that deep-links to one specific permission.
        Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri),
        Intent(android.provider.Settings.ACTION_MANAGE_APPLICATIONS_SETTINGS),
    )
    for (intent in intents) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (runCatching { ctx.startActivity(intent); true }.getOrDefault(false)) return
    }
}

/**
 * Open this app's system notification settings (the pre-13 path where there is no
 * runtime notification permission — the user can only re-enable notifications from
 * system settings). Falls back to the app-details screen.
 */
private fun openAppNotificationSettings(ctx: android.content.Context) {
    val intents = listOf(
        Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, ctx.packageName),
        Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", ctx.packageName, null)),
    )
    for (intent in intents) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (runCatching { ctx.startActivity(intent); true }.getOrDefault(false)) return
    }
}

/**
 * Share the app via the system share sheet (iOS "Share the app" parity). Sends a
 * plain-text pitch only — no scan data, findings, or file references ever leave the
 * app, consistent with the on-device-only invariant.
 */
private fun shareApp(ctx: android.content.Context) {
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, AboutContent.shareText)
    }
    val chooser = Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    runCatching { ctx.startActivity(chooser) }
}

/** A readable label for a picked SAF tree URI. */
internal fun folderLabel(uri: Uri): String {
    val last = uri.lastPathSegment ?: return "Selected folder"
    // The user picked the folder, but its NAME still comes from the filesystem, so
    // it is neutralized like any other untrusted display string.
    return last.substringAfterLast(':').displaySafeFileName.ifBlank { "Selected folder" }
}

// MARK: - Navigation drawer

@Composable
private fun AppDrawer(
    hasFolder: Boolean,
    hasScanned: Boolean,
    hasSkipped: Boolean,
    skippedCount: Int,
    onHome: () -> Unit,
    onFiles: () -> Unit,
    onDashboard: () -> Unit,
    onAllResults: () -> Unit,
    onInsights: () -> Unit,
    onChooseFolder: () -> Unit,
    onSettings: () -> Unit,
    onSkipped: () -> Unit,
) {
    ModalDrawerSheet {
      // Scrollable so every item stays reachable in landscape / large font
      // (design guide §3; audit D5) — the content can exceed a short viewport.
      Column(Modifier.verticalScroll(rememberScrollState())) {
        // Branded header.
        Column(
            Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.primaryContainer)
                .padding(20.dp)
                .padding(top = 24.dp),
        ) {
            // Ferret Scan brand logo on a white tile so the black-on-transparent
            // mark keeps contrast on any header tint / theme.
            Image(
                painter = painterResource(R.drawable.ferret_logo),
                contentDescription = "Ferret Scan logo",
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color.White)
                    .padding(4.dp),
            )
            Spacer(Modifier.height(8.dp))
            Text("Ferret Scan", style = MaterialTheme.typography.titleLarge,
                color = MaterialTheme.colorScheme.onPrimaryContainer)
            Text("Find sensitive data on device", style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onPrimaryContainer.copy(alpha = 0.8f))
        }

        Spacer(Modifier.height(8.dp))
        // Home returns to the at-a-glance landing (the start destination); always
        // available so any screen is one tap from the overview.
        NavigationDrawerItem(
            icon = { Icon(Icons.Default.Home, contentDescription = null) },
            label = { Text("Home") },
            selected = false,
            onClick = onHome,
            modifier = Modifier.padding(horizontal = 12.dp),
        )
        // Files (the folder's document list) is only meaningful once a folder is open.
        if (hasFolder) {
            NavigationDrawerItem(
                icon = { Icon(Icons.AutoMirrored.Filled.ListAlt, contentDescription = null) },
                label = { Text("Files") },
                selected = false,
                onClick = onFiles,
                modifier = Modifier.padding(horizontal = 12.dp),
            )
        }
        // "At a glance" views next. Dashboard reflects the current scan, so it's
        // shown once a folder is chosen; Insights (persistent history) is always
        // available and has its own empty state.
        if (hasFolder) {
            NavigationDrawerItem(
                icon = { Icon(Icons.Default.Dashboard, contentDescription = null) },
                label = { Text("Dashboard") },
                selected = false,
                onClick = onDashboard,
                modifier = Modifier.padding(horizontal = 12.dp),
            )
        }
        // All Results is a primary post-scan destination; give it a real nav entry
        // (audit D11) so it isn't reachable only via an easily-missed bottom-bar tap.
        if (hasScanned) {
            NavigationDrawerItem(
                icon = { Icon(Icons.AutoMirrored.Filled.ListAlt, contentDescription = null) },
                label = { Text("All Results") },
                selected = false,
                onClick = onAllResults,
                modifier = Modifier.padding(horizontal = 12.dp),
            )
        }
        NavigationDrawerItem(
            icon = { Icon(Icons.AutoMirrored.Filled.TrendingUp, contentDescription = null) },
            label = { Text("Insights") },
            selected = false,
            onClick = onInsights,
            modifier = Modifier.padding(horizontal = 12.dp),
        )
        HorizontalDivider(Modifier.padding(vertical = 8.dp))
        NavigationDrawerItem(
            icon = { Icon(Icons.Default.CreateNewFolder, contentDescription = null) },
            label = { Text("Choose folder") },
            selected = false,
            onClick = onChooseFolder,
            modifier = Modifier.padding(horizontal = 12.dp),
        )
        NavigationDrawerItem(
            icon = { Icon(Icons.Default.Tune, contentDescription = null) },
            label = { Text("Settings") },
            selected = false,
            onClick = onSettings,
            modifier = Modifier.padding(horizontal = 12.dp),
        )
        // Shown whenever a folder is open (badge only when something was skipped) so
        // the surface is discoverable and doesn't blink in and out (audit D16). The
        // Skipped screen has its own "nothing was skipped" empty state.
        if (hasFolder) {
            NavigationDrawerItem(
                icon = { Icon(Icons.Default.Block, contentDescription = null) },
                label = { Text("Skipped files") },
                badge = { if (hasSkipped) Text("$skippedCount") },
                selected = false,
                onClick = onSkipped,
                modifier = Modifier.padding(horizontal = 12.dp),
            )
        }

        // Appearance lives only in Settings now (was duplicated here — audit D13);
        // Settings is one tap above, so the drawer stays focused on navigation.
        Spacer(Modifier.height(12.dp))
      }
    }
}

/** Segmented System / Light / Dark selector. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ThemeModeSelector(mode: ThemeMode, onChange: (ThemeMode) -> Unit, modifier: Modifier = Modifier) {
    val options = listOf(
        Triple(ThemeMode.SYSTEM, "System", Icons.Default.BrightnessAuto),
        Triple(ThemeMode.LIGHT, "Light", Icons.Default.LightMode),
        Triple(ThemeMode.DARK, "Dark", Icons.Default.DarkMode),
    )
    SingleChoiceSegmentedButtonRow(modifier) {
        options.forEachIndexed { index, (value, label, icon) ->
            SegmentedButton(
                selected = mode == value,
                onClick = { onChange(value) },
                shape = SegmentedButtonDefaults.itemShape(index, options.size),
                icon = { Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp)) },
            ) { Text(label) }
        }
    }
}

// MARK: - Document list

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DocumentList(
    state: ScanUiState,
    group: DocGroupMode,
    sort: DocSortMode,
    search: String,
    canRefresh: Boolean,
    onSearch: (String) -> Unit,
    onRefresh: () -> Unit,
    onDismissDelta: () -> Unit,
    onOpen: (FoundDocument) -> Unit,
    onShowSkipped: () -> Unit,
    onRemove: (FoundDocument) -> Unit,
) {
    // Organize the list per the current group/sort/search. Recomputed only when an
    // input changes; the organizer is pure so this is cheap and testable.
    val sections = remember(state.documents, state.visibleFindingsByPath, group, sort, search) {
        DocumentOrganizer.organize(state.documents, state.visibleFindingsByPath, group, sort, search)
    }

    Column(Modifier.fillMaxSize()) {
        SummaryHeader(state, onShowSkipped)
        DeltaBanner(state.delta, onDismissDelta)

        when {
            // Initial find (no documents yet): full-screen spinner. A re-find that
            // already has a list uses the pull-to-refresh indicator instead (below).
            state.isScanning && state.documents.isEmpty() -> Box(Modifier.fillMaxSize(), Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    CircularProgressIndicator()
                    Spacer(Modifier.height(12.dp))
                    Text("Finding documents in ${state.folderName}…")
                }
            }
            state.documents.isEmpty() -> NoDocuments(
                folderName = state.folderName,
                // Stopping during enumeration also lands here with an empty list — and
                // "didn't find any files it can scan" would then be a factual claim
                // about a folder that was never finished being read.
                stopped = state.wasCancelled,
                onRetry = if (canRefresh) onRefresh else null,
            )
            else -> {
                DocumentSearchField(search, state.documents.size, onSearch)
                if (sections.isEmpty()) {
                    NoMatches(search)
                } else {
                    // Pull-to-refresh re-enumerates the folder (and re-scans if
                    // results are already shown). Only for SAF folders — sample data
                    // has no source to re-read (canRefresh=false → plain list).
                    val listContent: @Composable () -> Unit = {
                        LazyColumn(Modifier.fillMaxSize()) {
                            sections.forEach { section ->
                                item(key = "section:${section.id}") {
                                    SectionHeaderRow(section.title, section.icon)
                                }
                                items(section.documents, key = { it.id }) { doc ->
                                    SwipeToRemove(onRemove = { onRemove(doc) }) {
                                        DocumentRow(
                                            doc = doc,
                                            findings = state.visibleFindingsByPath[doc.path],
                                            onClick = { onOpen(doc) },
                                        )
                                    }
                                    HorizontalDivider()
                                }
                            }
                        }
                    }
                    if (canRefresh) {
                        PullToRefreshBox(
                            isRefreshing = state.isScanning || state.isDetecting,
                            onRefresh = onRefresh,
                            modifier = Modifier.fillMaxSize(),
                        ) { listContent() }
                    } else {
                        listContent()
                    }
                }
            }
        }
    }
}

/** Search field for the document list; placeholder reflects the total file count. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DocumentSearchField(search: String, total: Int, onSearch: (String) -> Unit) {
    OutlinedTextField(
        value = search,
        onValueChange = onSearch,
        singleLine = true,
        placeholder = { Text("Search ${pluralize(total, "file")}") },
        leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
        trailingIcon = {
            if (search.isNotEmpty()) {
                IconButton(onClick = { onSearch("") }) {
                    Icon(Icons.Default.Close, contentDescription = "Clear search")
                }
            }
        },
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 6.dp),
    )
}

/** A section header row within the grouped document list. */
@Composable
private fun SectionHeaderRow(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector?) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
        }
        Text(title, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
    }
}

/** Empty state when a search/group filters everything out. */
@Composable
private fun NoMatches(search: String) {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(Icons.Default.Search, contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(48.dp))
        Spacer(Modifier.height(12.dp))
        Text("No matches", style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(8.dp))
        Text("No documents match “$search”.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * Group + sort control for the document list. Uses the sort icon (organize is
 * ordering, not filtering — audit D6), tinted when a non-default option is active
 * so the user can tell the list is organized. Findings-based options are DISABLED
 * (not hidden) before a content scan, so users can see the full option set (audit
 * D10); the selected one always stays visible in its own menu.
 */
@Composable
private fun DocumentOrganizeMenu(
    group: DocGroupMode,
    sort: DocSortMode,
    hasScanned: Boolean,
    onGroup: (DocGroupMode) -> Unit,
    onSort: (DocSortMode) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    val organized = group != DocGroupMode.NONE || sort != DocSortMode.NAME

    IconButton(onClick = { open = true }) {
        Icon(
            Icons.AutoMirrored.Filled.Sort,
            contentDescription = "Group and sort",
            tint = if (organized) MaterialTheme.colorScheme.primary else LocalContentColor.current,
        )
    }
    DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
        MenuSectionLabel("Group by")
        DocGroupMode.entries.forEach { mode ->
            // Findings grouping needs a content scan; disabled (with a hint) until then.
            val gated = mode == DocGroupMode.FINDINGS && !hasScanned
            DropdownMenuItem(
                text = { Text(mode.label) },
                enabled = !gated || group == mode,
                onClick = { onGroup(mode); open = false },
                leadingIcon = { Icon(mode.icon, contentDescription = null) },
                trailingIcon = {
                    when {
                        group == mode -> Icon(Icons.Default.Check, contentDescription = null)
                        gated -> Text("Scan first", style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                },
            )
        }
        HorizontalDivider()
        MenuSectionLabel("Sort by")
        DocSortMode.entries.forEach { mode ->
            val gated = mode == DocSortMode.FINDINGS_DESC && !hasScanned
            DropdownMenuItem(
                text = { Text(mode.label) },
                enabled = !gated || sort == mode,
                onClick = { onSort(mode); open = false },
                trailingIcon = {
                    when {
                        sort == mode -> Icon(Icons.Default.Check, contentDescription = null)
                        gated -> Text("Scan first", style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                },
            )
        }
    }
}

/** A small non-interactive label heading a group of dropdown items. */
@Composable
private fun MenuSectionLabel(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.labelMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
    )
}

@Composable
private fun SummaryHeader(state: ScanUiState, onShowSkipped: () -> Unit) {
    Surface(tonalElevation = 2.dp) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Default.Folder, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(state.folderName, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    "${pluralize(state.totalFiles, "file")} seen",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (state.skipped > 0) {
                // A chip, not a 16dp text link: 48dp interactive frame, visible
                // boundary, and real button semantics (audit C7).
                AssistChip(
                    onClick = onShowSkipped,
                    label = { Text("${state.skipped} skipped") },
                    leadingIcon = {
                        Icon(Icons.Default.Block, contentDescription = null,
                            modifier = Modifier.size(AssistChipDefaults.IconSize))
                    },
                )
            }
        }
    }
}

/**
 * A brief, dismissible banner announcing what changed after a refresh ("3 new · 1
 * removed"). Auto-dismisses after 4s (matching iOS); tap ✕ to dismiss sooner.
 * Shown only when there were actual changes — a no-change refresh stays quiet.
 */
@Composable
private fun DeltaBanner(delta: ScanDelta?, onDismiss: () -> Unit) {
    val visible = delta != null && delta.hasChanges
    // Auto-dismiss after 4s. Keyed on the delta so a new refresh restarts the timer.
    // Only armed while visible so a stale timer can't fire against a cleared banner.
    if (visible) {
        LaunchedEffect(delta) {
            kotlinx.coroutines.delay(4000)
            onDismiss()
        }
    }
    // Hold the last banner label so it stays legible through the exit animation, when
    // `delta` has already gone null/no-changes but the content is still composed.
    var lastLabel by remember { mutableStateOf("") }
    // The `delta != null` here can never be false — `visible` already established it —
    // but it cannot be removed: Kotlin will not smart-cast `delta` from a Boolean held
    // in another variable, so without it `delta.label` does not compile. The redundancy
    // is load-bearing for the type checker, not an oversight.
    //
    // CodeQL's java/useless-null-check flags it, correctly, and there is no spelling
    // that both compiles and satisfies the query: rewriting it as
    // `if (visible) delta?.let { ... }` was measured and re-raised the same alert,
    // because `?.` lowers to a null test the query still sees as dominated. Dismissed
    // as won't-fix rather than restructured, since every alternative trades a clear
    // four-word guard for indirection that exists only to satisfy a linter.
    if (visible && delta != null) lastLabel = delta.label
    // Slide + fade in/out from the top so the banner eases in and the list reflow is
    // smoothed on dismiss, rather than the row popping in/out (iOS animates this).
    AnimatedVisibility(
        visible = visible,
        enter = slideInVertically { -it } + fadeIn(),
        exit = slideOutVertically { -it } + fadeOut(),
    ) {
        Surface(color = MaterialTheme.colorScheme.secondaryContainer, modifier = Modifier.fillMaxWidth()) {
            Row(
                Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Default.Autorenew, contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSecondaryContainer, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(10.dp))
                Text(lastLabel, Modifier.weight(1f),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSecondaryContainer)
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "Dismiss",
                        tint = MaterialTheme.colorScheme.onSecondaryContainer)
                }
            }
        }
    }
}

/**
 * Wraps a list row with swipe-to-dismiss removal (either direction). Replaces the
 * always-visible trash icon (audit D3/C10): a destructive control no longer sits a
 * tap away from the row's own action, and removal is reversible via the Undo
 * snackbar the caller shows. A red background with a trash icon reveals under the
 * swipe so the gesture is discoverable.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SwipeToRemove(onRemove: () -> Unit, content: @Composable () -> Unit) {
    val dismissState = rememberSwipeToDismissBoxState(
        confirmValueChange = { value ->
            // Trigger removal but return false: the row leaves via the list update
            // (onRemove drops it from state), so the box shouldn't also hold a
            // "dismissed" state that races the item's disposal. Undo re-inserts it.
            if (value != SwipeToDismissBoxValue.Settled) onRemove()
            false
        },
    )
    SwipeToDismissBox(
        state = dismissState,
        backgroundContent = {
            Box(
                Modifier.fillMaxSize()
                    .background(MaterialTheme.colorScheme.errorContainer)
                    .padding(horizontal = 20.dp),
                contentAlignment = when (dismissState.dismissDirection) {
                    SwipeToDismissBoxValue.StartToEnd -> Alignment.CenterStart
                    else -> Alignment.CenterEnd
                },
            ) {
                Icon(Icons.Default.Delete, contentDescription = null,
                    tint = MaterialTheme.colorScheme.onErrorContainer)
            }
        },
    ) { content() }
}

@Composable
private fun DocumentRow(
    doc: FoundDocument,
    findings: FileFindings?,
    onClick: () -> Unit,
) {
    ListItem(
        headlineContent = { Text(doc.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            if (findings != null && findings.findingCount > 0) {
                Row {
                    if (findings.high > 0) CountChip(findings.high, Confidence.HIGH)
                    if (findings.medium > 0) CountChip(findings.medium, Confidence.MEDIUM)
                    if (findings.low > 0) CountChip(findings.low, Confidence.LOW)
                }
            } else if (findings != null && findings.isVerifiedClean) {
                Text("Clean", color = BrandSuccess, style = MaterialTheme.typography.bodySmall)
            } else if (findings != null) {
                // Zero findings but the engine did not read all of it. Deliberately NOT a
                // green "Clean" and NOT CheckCircle: the whole point is that it must not
                // read as a pass. Schedule is the icon DocumentOrganizer already uses for
                // this bucket, and the detail screen for the same caveat.
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Schedule, contentDescription = null,
                        tint = MaterialTheme.colorScheme.tertiary, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("Not fully scanned", color = MaterialTheme.colorScheme.tertiary,
                        style = MaterialTheme.typography.bodySmall)
                }
            } else {
                Text(doc.sizeHuman, style = MaterialTheme.typography.bodySmall)
            }
        },
        leadingContent = {
            Icon(Icons.Default.Description, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        },
        trailingContent = {
            if (findings != null && findings.findingCount > 0) {
                CountBadge(findings.findingCount, findings.topConfidence)
            }
        },
        modifier = Modifier.clickable(onClick = onClick),
    )
}

/** Coarse scan-bar phase, so the crossfade only fires on real state changes. */
private enum class ScanBarState { IDLE, DETECTING, RESULTS }

@Composable
private fun ScanBar(
    state: ScanUiState,
    coverage: CoverageInfo,
    onScan: () -> Unit,
    onCancel: () -> Unit,
    onViewAll: () -> Unit,
) {
    if (!state.hasFolder || state.documents.isEmpty()) return
    Surface(tonalElevation = 3.dp) {
        // navigationBarsPadding keeps the bar's content above the system nav /
        // gesture area so the scan button, results, and rescan aren't covered by
        // the home/back controls.
        Box(
            Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(16.dp)
        ) {
            // Crossfade between the three scan-bar states (scan button → progress →
            // results) instead of a hard swap, so the feedback moment the user is
            // watching dissolves rather than jumps (iOS crossfades this bar). Keyed on
            // a coarse state enum so recompositions within one state (e.g. progress %)
            // don't re-trigger the transition.
            val barState = when {
                state.isDetecting -> ScanBarState.DETECTING
                state.hasScanned -> ScanBarState.RESULTS
                else -> ScanBarState.IDLE
            }
            AnimatedContent(
                targetState = barState,
                transitionSpec = { fadeIn(tween(300)) togetherWith fadeOut(tween(300)) },
                label = "scanBar",
            ) { s ->
                when (s) {
                    ScanBarState.DETECTING -> Row(
                        Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                "Scanning for sensitive data… ${(state.detectProgress * 100).toInt()}%",
                                style = MaterialTheme.typography.bodySmall,
                                // Announce scan progress to screen readers (WCAG 4.1.3):
                                // a TalkBack user who taps Scan otherwise hears nothing.
                                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                            )
                            Spacer(Modifier.height(6.dp))
                            LinearProgressIndicator(progress = { state.detectProgress }, modifier = Modifier.fillMaxWidth())
                        }
                        // Long operations stay under the user's control: cancel keeps any
                        // partial results already published (design guide §2).
                        TextButton(onClick = onCancel) { Text("Cancel") }
                    }
                    ScanBarState.RESULTS -> ResultsSummaryBar(state, coverage, onViewAll, onScan)
                    ScanBarState.IDLE -> Button(onClick = onScan, modifier = Modifier.fillMaxWidth()) {
                        Icon(Icons.Default.Search, contentDescription = null)
                        Spacer(Modifier.width(8.dp))
                        Text("Scan ${pluralize(state.documents.size, "file")} for sensitive data")
                    }
                }
            }
        }
    }
}

/**
 * What the current scan actually covered, so clean verdicts can carry their scope
 * (a security verdict must state its scope — design guide §2): how many detectors
 * ran vs. exist, and whether low-confidence findings are hidden from display.
 */
data class CoverageInfo(
    val enabledDetectors: Int,
    val totalDetectors: Int,
    val sensitivity: FindingSensitivity,
) {
    val narrowed: Boolean
        get() = sensitivity != FindingSensitivity.EVERYTHING ||
            (totalDetectors > 0 && enabledDetectors < totalDetectors)

    /** e.g. "9 of 12 detectors · high-risk findings only", or null when full coverage. */
    val caveat: String?
        get() {
            if (!narrowed) return null
            val parts = buildList {
                if (totalDetectors > 0 && enabledDetectors < totalDetectors) {
                    add("$enabledDetectors of $totalDetectors detectors")
                }
                // Name the band(s) actually withheld. A flat "low-confidence hidden"
                // understates HIGH_ONLY, which withholds the MEDIUM band as well — and a
                // report that omits medium findings while claiming only lows were hidden
                // misrepresents its own coverage. That is worse than saying nothing,
                // because it reads as a complete disclosure.
                when (sensitivity) {
                    FindingSensitivity.HIGH_ONLY -> add("high-risk findings only")
                    FindingSensitivity.BALANCED -> add("low-confidence hidden")
                    FindingSensitivity.EVERYTHING -> {}
                }
            }
            return parts.joinToString(" · ")
        }
}

@Composable
private fun ResultsSummaryBar(
    state: ScanUiState,
    coverage: CoverageInfo,
    onViewAll: () -> Unit,
    onRescan: () -> Unit,
) {
    Column(Modifier.fillMaxWidth()) {
        // A stopped scan reached only some of the files, so — exactly like an unreadable
        // file — the verdict below is PARTIAL. This bar persists (unlike the completion
        // snackbar), so without it "All Clear" sits on screen indefinitely for a scan
        // the user cut short.
        if (state.wasCancelled) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(bottom = 6.dp)) {
                Icon(Icons.Default.Warning, contentDescription = null,
                    tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(
                    "You stopped this scan — results cover only the files it reached",
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
        // Files that could not be read mean the verdict below is PARTIAL — say so
        // before the verdict, in the error color (fail loudly, design guide §2).
        if (state.isPartial) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(bottom = 6.dp)) {
                Icon(Icons.Default.Warning, contentDescription = null,
                    tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(
                    state.partialLine.orEmpty(),
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).clickableNoRipple { if (state.totalFindings > 0) onViewAll() }) {
                // A zero-findings result earns the green seal only when nothing about the
                // scan undercuts it. Three ways it can be undercut, in precedence order:
                // the user stopped the scan, the engine could not fully read some files,
                // or the level withheld whole confidence bands. The first two are matters
                // of COVERAGE and cost the green entirely; the third keeps it but must say
                // what it did not look at, which is what cleanHeadline/cleanCaveat are for.
                val notExamined = state.filesNotExaminedWithoutFindings + state.filesWithNoResult
                if (state.totalFindings == 0 && state.wasCancelled) {
                    // NOT the green all-clear: a zero-findings result from a scan that
                    // was stopped says nothing about the files it never opened. Neutral
                    // color and "so far" wording, qualified by the line above.
                    Text("No findings so far", fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else if (state.totalFindings == 0 && notExamined > 0) {
                    // Zero findings over files the engine never fully read is not a clean
                    // result, it is an unknown one. Amber, and it names the count so the
                    // user can see how much of the verdict is missing.
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Schedule, contentDescription = null,
                            tint = MaterialTheme.colorScheme.tertiary, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(
                            "No findings — ${pluralize(notExamined, "file")} not fully examined",
                            color = MaterialTheme.colorScheme.tertiary,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                } else if (state.totalFindings == 0) {
                    // Level-aware: "No sensitive data found" is only true at EVERYTHING.
                    // At the narrower levels those words assert something the app did not
                    // check, so the headline changes AND names the bands it skipped.
                    Text(state.sensitivity.cleanHeadline, color = BrandSuccess,
                        fontWeight = FontWeight.Bold)
                    state.sensitivity.cleanCaveat?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                } else {
                    Text(
                        "${pluralize(state.totalFindings, "finding")} in ${pluralize(state.filesWithHits, "file")}",
                        fontWeight = FontWeight.Bold,
                    )
                    if (state.totalHigh > 0) {
                        Text("${state.totalHigh} high-risk — review now",
                            color = Confidence.HIGH.color, style = MaterialTheme.typography.bodySmall)
                    }
                }
                // A verdict without its scope invites false confidence: note narrowed
                // coverage (disabled detectors / hidden low-confidence) right here.
                coverage.caveat?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            TextButton(onClick = onRescan) {
                Icon(Icons.Default.Refresh, contentDescription = null)
                Spacer(Modifier.width(4.dp))
                Text("Rescan")
            }
        }
    }
}

// MARK: - Empty states

@Composable
private fun EmptyState(onChoose: () -> Unit, onLoadSample: (() -> Unit)? = null) {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(Icons.Default.FolderOpen, contentDescription = null, tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(64.dp))
        Spacer(Modifier.height(16.dp))
        Text("Find sensitive data", style = MaterialTheme.typography.headlineSmall)
        Spacer(Modifier.height(8.dp))
        Text(
            "Choose a folder and Ferret Scan will list every file it can scan — then show " +
                "exactly what sensitive data it finds in each one.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Spacer(Modifier.height(20.dp))
        Button(onClick = onChoose) {
            Icon(Icons.Default.CreateNewFolder, contentDescription = null)
            Spacer(Modifier.width(8.dp))
            Text("Choose Folder")
        }
        // State the privacy promise BEFORE the user hands over a folder — the trust
        // moment (design guide §5; audit E1). This is the app's core value.
        Spacer(Modifier.height(24.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Lock, contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            Text(
                "100% on-device. Nothing leaves your phone; scanned copies are deleted immediately.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        // Debug builds only: seed a demo folder so the scanner can be exercised
        // without picking files. Never present in a release build.
        if (onLoadSample != null) {
            Spacer(Modifier.height(8.dp))
            TextButton(onClick = onLoadSample) {
                Icon(Icons.Default.Science, contentDescription = null)
                Spacer(Modifier.width(8.dp))
                Text("Load sample data")
            }
        }
    }
}

/**
 * Empty document list. [stopped] distinguishes the two very different reasons the list
 * can be empty: the folder really holds nothing scannable, or the user stopped the app
 * before it finished reading the folder. Only the first is a fact about the folder — and
 * the stopped case gets the retry the scan bar cannot offer (it hides itself when there
 * are no documents), so this is not a dead end.
 */
@Composable
private fun NoDocuments(folderName: String, stopped: Boolean = false, onRetry: (() -> Unit)? = null) {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(Icons.AutoMirrored.Filled.HelpOutline, contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(52.dp))
        Spacer(Modifier.height(12.dp))
        Text(
            if (stopped) "Stopped before the folder was read" else "No scannable documents",
            style = MaterialTheme.typography.titleMedium,
        )
        Spacer(Modifier.height(8.dp))
        Text(
            if (stopped) {
                "You stopped before Ferret Scan finished reading “$folderName”, so this " +
                    "list is incomplete — it isn't a result about the folder."
            } else {
                "Ferret Scan didn't find any files it can scan in “$folderName”."
            },
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (stopped && onRetry != null) {
            Spacer(Modifier.height(16.dp))
            Button(onClick = onRetry) {
                Icon(Icons.Default.Refresh, contentDescription = null)
                Spacer(Modifier.width(8.dp))
                Text("Read the folder again")
            }
        }
    }
}
