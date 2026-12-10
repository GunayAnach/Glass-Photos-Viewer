using System.Text.RegularExpressions;

namespace GlassPhotoViewer.Core.Tests;

public sealed class WindowsInterfaceParityTests
{
    [Theory]
    [InlineData(1200, 800, "Landscape")]
    [InlineData(800, 1200, "Portrait")]
    [InlineData(800, 800, "Portrait")]
    public void PrintOrientationFollowsDisplayedPhotoDimensions(double width, double height, string expected)
    {
        Assert.Equal(expected, PhotoPrintLayout.Orientation(width, height).ToString());
    }

    [Fact]
    public void PrintButtonIsInTheInformationSectionAndUsesNativePrintPipelines()
    {
        var xaml = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory, "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml")));
        var windowsCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory, "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")));
        var macCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory, "../../../../../OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift")));

        Assert.Contains("x:Name=\"PrintButton\"", xaml);
        Assert.Contains("PrintPhoto_Click", xaml);
        Assert.Contains("new PhotoPrintPipeline", windowsCode);
        var printCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory, "../../../../GlassPhotoViewer.WinUI/PhotoPrintPipeline.cs")));
        Assert.Contains("GetDefaultPrinter", printCode);
        Assert.Contains("DocumentProperties", printCode);
        Assert.Contains("DmInPrompt", printCode);
        Assert.Contains("SetApartmentState(ApartmentState.STA)", printCode);
        Assert.Contains("CreateDC", printCode);
        Assert.DoesNotContain("ShowPrintUIForWindowAsync", printCode);
        Assert.DoesNotContain("System.Windows.Forms.PrintDialog", printCode);
        Assert.Contains("ExifOrientationMode.RespectExifOrientation", printCode);
        Assert.Contains("decoder.OrientedPixelWidth > decoder.OrientedPixelHeight", printCode);
        Assert.Contains("mode.Orientation = (short)(landscape ? 2 : 1)", printCode);
        Assert.Contains("NSPrintOperation", macCode);
        Assert.Contains("printInfo.orientation", macCode);
    }

    [Fact]
    public void AppIconIsConfiguredForTheExecutableAndRuntimeWindow()
    {
        var projectDirectory = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI"));
        var project = File.ReadAllText(Path.Combine(projectDirectory, "GlassPhotoViewer.WinUI.csproj"));
        var windowCode = File.ReadAllText(Path.Combine(projectDirectory, "MainWindow.xaml.cs"));

        Assert.Contains("<ApplicationIcon>Assets\\GlassPhotoViewer.ico</ApplicationIcon>", project);
        Assert.True(File.Exists(Path.Combine(projectDirectory, "Assets", "GlassPhotoViewer.ico")));
        Assert.Contains("_appWindow.SetIcon", windowCode);
        Assert.Contains("AppContext.BaseDirectory", windowCode);
    }

    [Fact]
    public void WindowTitleUsesResponsivePathFormatting()
    {
        var windowCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")));

        Assert.Contains("WindowTitleFormatter.Format", windowCode);
        Assert.Contains("_appWindow.Changed +=", windowCode);
        Assert.Contains("DidSizeChange", windowCode);
    }

    [Fact]
    public void WindowPlacementIsRestoredAndSaved()
    {
        var windowCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")));

        Assert.Contains("WindowPlacementStore.Load", windowCode);
        Assert.Contains("WindowPlacementStore.Save", windowCode);
        Assert.Contains("DidPositionChange", windowCode);
        Assert.Contains("MoveAndResize", windowCode);
        Assert.Contains("OverlappedPresenterState.Restored", windowCode);
        Assert.Contains("\"Glass Photo Viewer\"", windowCode);
        Assert.Contains("_legacyWindowPlacementPath", windowCode);
        Assert.Contains("\"Glass Photos\"", windowCode);
        Assert.DoesNotContain("Math.Max(placement.Width, 800)", windowCode);
        Assert.DoesNotContain("Math.Max(placement.Height, 600)", windowCode);
    }

    [Fact]
    public void WindowsInfoSidebarMatchesMacInformationFields()
    {
        var windowsSource = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")));
        var macSource = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift")));

        static string[] DistinctLabels(string source, string pattern) =>
            Regex.Matches(source, pattern)
                .Select(match => match.Groups[1].Value)
                .Distinct(StringComparer.Ordinal)
                .ToArray();

        var macLabels = new[] { "File Name", "File Path" }
            .Concat(DistinctLabels(macSource, "exifData\\.append\\(\\(\"([^\"]+)\""))
            .ToArray();
        var windowsLabels = new[] { "File Name", "File Path" }
            .Concat(DistinctLabels(windowsSource, "rows\\.Add\\(\\(\"([^\"]+)\""))
            .ToArray();

        Assert.Equal(macLabels, windowsLabels);
    }

    [Fact]
    public void WindowsAndMacUseTheSameReleaseVersion()
    {
        var windowsProject = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/GlassPhotoViewer.WinUI.csproj")));
        var macProject = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../OSx/GlassPhotoViewer.xcodeproj/project.pbxproj")));

        Assert.Contains("<Version>1.2.5</Version>", windowsProject);
        Assert.Contains("MARKETING_VERSION = 1.2.5;", macProject);
    }

    [Fact]
    public void ViewerUsesTheSameVisualStructureAsTheMacInterface()
    {
        var xamlPath = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml"));
        var xaml = File.ReadAllText(xamlPath);

        Assert.Contains("x:Name=\"TopHeader\"", xaml);
        Assert.Contains("x:Name=\"InfoSidebar\"", xaml);
        Assert.Contains("Content=\"Open Folder…\"", xaml);
        Assert.Contains("Text=\"Glass Photo Viewer\"", xaml);
        Assert.Contains("x:Name=\"RenamePanel\"", xaml);
        Assert.Contains("x:Name=\"RotateLeftButton\"", xaml);
        Assert.Contains("Click=\"RotateLeft_Click\"", xaml);
        Assert.Contains("x:Name=\"RotateRightButton\"", xaml);
        Assert.Contains("Click=\"RotateRight_Click\"", xaml);
        Assert.Contains("x:Name=\"InfoRows\"", xaml);
        Assert.Contains("Click=\"Share_Click\"", xaml);
        Assert.Contains("x:Name=\"FullScreenButton\"", xaml);
        Assert.Contains("x:Name=\"DeleteButton\"", xaml);
        Assert.True(
            xaml.IndexOf("x:Name=\"DeleteButton\"", StringComparison.Ordinal) <
            xaml.IndexOf("x:Name=\"FullScreenButton\"", StringComparison.Ordinal),
            "Fullscreen must appear after Delete so it is the rightmost toolbar action.");
        Assert.Contains("x:Name=\"CropButton\"", xaml);
        Assert.Contains("Click=\"Crop_Click\"", xaml);
        Assert.Contains("x:Name=\"CropOverlay\"", xaml);
        Assert.Contains("x:Name=\"CropSelection\"", xaml);
        Assert.Contains("<Grid.KeyboardAccelerators>", xaml);
        Assert.Contains("Key=\"Left\" Invoked=\"Previous_Invoked\"", xaml);
        Assert.Contains("Key=\"Right\" Invoked=\"Next_Invoked\"", xaml);
        Assert.Contains("Key=\"Up\" Invoked=\"RotateLeft_Invoked\"", xaml);
        Assert.Contains("Key=\"Down\" Invoked=\"RotateRight_Invoked\"", xaml);
        Assert.Contains("Key=\"Space\" Invoked=\"ToggleFit_Invoked\"", xaml);
        Assert.Contains("Key=\"Enter\" Invoked=\"Rename_Invoked\"", xaml);
        Assert.Contains("Key=\"F2\" Invoked=\"RenameOnly_Invoked\"", xaml);
        Assert.Contains("Key=\"I\" Invoked=\"Info_Invoked\"", xaml);
        Assert.Contains("Key=\"C\" Invoked=\"Crop_Invoked\"", xaml);
        Assert.Contains("Key=\"Delete\" Invoked=\"Delete_Invoked\"", xaml);
        Assert.Contains("Key=\"Back\" Invoked=\"Delete_Invoked\"", xaml);
        Assert.Contains("Key=\"F\" Invoked=\"FullScreen_Invoked\"", xaml);
        Assert.Contains("Key=\"F11\" Invoked=\"FullScreen_Invoked\"", xaml);
        Assert.Contains("Key=\"Escape\" Invoked=\"Escape_Invoked\"", xaml);
        Assert.Contains("Key=\"P\" Modifiers=\"Control\" Invoked=\"Print_Invoked\"", xaml);
        Assert.Contains("Key=\"O\" Modifiers=\"Control\" Invoked=\"OpenFolder_Invoked\"", xaml);
        Assert.DoesNotContain("<CommandBar", xaml);
    }

    [Fact]
    public void ViewerBackgroundCanToggleBetweenLightAndDarkOnBothPlatforms()
    {
        var windowsXaml = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml")));
        var windowsCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")))
            .Replace("\r\n", "\n");
        var macSource = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift")));

        Assert.Contains("<Grid x:Name=\"RootGrid\" Background=\"#0B1220\" RequestedTheme=\"Dark\">", windowsXaml);
        Assert.Contains("x:Name=\"ViewerBackgroundButton\"", windowsXaml);
        Assert.Contains("Click=\"ToggleViewerBackground_Click\"", windowsXaml);
        Assert.Contains("private bool _isLightBackground", windowsCode);
        Assert.Contains("RootGrid.Background =", windowsCode);
        Assert.Contains("PhotoViewport.Background =", windowsCode);
        Assert.Contains("InfoSidebar.Background =", windowsCode);
        Assert.Contains("TopHeader.Background =", windowsCode);
        Assert.Contains("InfoHeader.Background =", windowsCode);
        Assert.Contains("ViewerBackgroundPalette.dark", macSource);
        Assert.Contains("ViewerBackgroundPalette.light", macSource);
        Assert.Contains("onToggleBackground", macSource);
        Assert.Contains("sun.max.fill", macSource);
        Assert.Contains("moon.fill", macSource);
    }

    [Fact]
    public void LightModeRecolorsInterfaceChromeAndTextOnBothPlatforms()
    {
        var windowsXaml = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml")));
        var windowsCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")))
            .Replace("\r\n", "\n");
        var macSource = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift")));

        Assert.Contains("RootGrid.RequestedTheme = _isLightBackground ? ElementTheme.Light : ElementTheme.Dark;", windowsCode);
        Assert.Contains("var surfaceColor = _isLightBackground", windowsCode);
        Assert.Contains("var surfaceColor = _isLightBackground\n            ? ColorHelper.FromArgb(255, 238, 236, 230)\n            : ColorHelper.FromArgb(255, 11, 18, 32);", windowsCode);
        Assert.Contains("InfoSidebar.Background = new SolidColorBrush(surfaceColor);", windowsCode);
        Assert.Contains("var headerColor = _isLightBackground", windowsCode);
        Assert.Contains("var borderColor = _isLightBackground", windowsCode);
        Assert.Contains("TextFillColorPrimaryBrush", windowsXaml);
        Assert.Contains("TextFillColorSecondaryBrush", windowsXaml);
        Assert.DoesNotContain("Foreground=\"White\"", windowsXaml);
        Assert.Contains(".preferredColorScheme(isLightBackground ? .light : .dark)", macSource);
        Assert.DoesNotContain(".preferredColorScheme(.dark)", macSource);
        Assert.Contains("static let light = Color(red: 238.0 / 255.0, green: 236.0 / 255.0, blue: 230.0 / 255.0)", macSource);
        Assert.Contains("static let lightSecondary = Color(red: 82.0 / 255.0, green: 82.0 / 255.0, blue: 82.0 / 255.0)", macSource);
        Assert.Contains("static let lightDestructive = Color(red: 180.0 / 255.0, green: 35.0 / 255.0, blue: 24.0 / 255.0)", macSource);
        Assert.Contains("static let lightSuccess = Color(red: 27.0 / 255.0, green: 94.0 / 255.0, blue: 32.0 / 255.0)", macSource);
        Assert.Contains("static let lightAccent = Color(red: 0.0, green: 83.0 / 255.0, blue: 164.0 / 255.0)", macSource);
        Assert.Contains("isLightBackground ? .black : .white", macSource);
        Assert.Contains("ViewerForegroundPalette.primary(isLightBackground)", macSource);
        Assert.Contains("ViewerForegroundPalette.secondary(isLightBackground)", macSource);
        Assert.Contains("ViewerForegroundPalette.destructive(isLightBackground)", macSource);
        Assert.Contains("ViewerForegroundPalette.success(isLightBackground)", macSource);
        Assert.Contains("ViewerForegroundPalette.accent(isLightBackground)", macSource);
        Assert.DoesNotContain(".foregroundStyle(.primary)", macSource);
        Assert.DoesNotContain(".foregroundStyle(.secondary)", macSource);
        Assert.Contains("DeleteIconText.Foreground = new SolidColorBrush", windowsCode);
        Assert.Contains("ColorHelper.FromArgb(255, 180, 35, 24)", windowsCode);
        Assert.Contains("ColorHelper.FromArgb(255, 27, 94, 32)", windowsCode);
        Assert.Contains("x:Name=\"DeleteIconText\"", windowsXaml);
        Assert.Contains("Foreground=\"#FF453A\"", windowsXaml);
        Assert.Contains("isLightBackground: isLightBackground", macSource);
        Assert.Contains(".fill(isLightBackground ? Color.black : Color.white)", macSource);
    }

    [Fact]
    public void LightModeForegroundAndAccentColorsMeetContrastTargets()
    {
        var lightSurface = (Red: 238, Green: 236, Blue: 230);

        Assert.True(ContrastRatio((0, 0, 0), lightSurface) >= 4.5, "Primary text must meet WCAG AA normal-text contrast.");
        Assert.True(ContrastRatio((82, 82, 82), lightSurface) >= 4.5, "Secondary text must meet WCAG AA normal-text contrast.");
        Assert.True(ContrastRatio((180, 35, 24), lightSurface) >= 3.0, "Destructive icons must meet non-text contrast.");
        Assert.True(ContrastRatio((27, 94, 32), lightSurface) >= 3.0, "Success icons must meet non-text contrast.");
        Assert.True(ContrastRatio((0, 83, 164), lightSurface) >= 3.0, "Accent icons must meet non-text contrast.");
        var winUiPrimary = CompositeOver((0, 0, 0), lightSurface, alpha: 228); // #E4000000
        Assert.True(ContrastRatio(winUiPrimary, lightSurface) >= 4.5, "WinUI primary text must meet WCAG AA normal-text contrast.");
        var winUiSecondary = CompositeOver((0, 0, 0), lightSurface, alpha: 158); // #9E000000
        Assert.True(ContrastRatio(winUiSecondary, lightSurface) >= 4.5, "WinUI secondary text must meet WCAG AA normal-text contrast.");
    }

    [Fact]
    public void LightModeButtonsUseExplicitFillsAndVisibleOutlines()
    {
        var windowsXaml = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml")));
        var windowsCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")))
            .Replace("\r\n", "\n");
        var macSource = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift")));

        Assert.Contains("private struct ViewerControlButtonStyle: ButtonStyle", macSource);
        Assert.Contains("static let lightFill = Color(red: 248.0 / 255.0, green: 247.0 / 255.0, blue: 243.0 / 255.0)", macSource);
        Assert.Contains("static let lightOutline = Color(red: 119.0 / 255.0, green: 115.0 / 255.0, blue: 106.0 / 255.0)", macSource);
        Assert.Contains("static let darkFill = Color(red: 31.0 / 255.0, green: 41.0 / 255.0, blue: 55.0 / 255.0)", macSource);
        Assert.Contains("static let darkOutline = Color(red: 119.0 / 255.0, green: 130.0 / 255.0, blue: 154.0 / 255.0)", macSource);
        Assert.Contains("isLightBackground ? ViewerControlPalette.lightOutline : ViewerControlPalette.darkOutline", macSource);
        Assert.Contains("lineWidth: 1", macSource);
        Assert.Contains(".buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))", macSource);
        Assert.DoesNotContain(".buttonStyle(.plain)", macSource);
        Assert.DoesNotContain(".buttonStyle(.bordered)", macSource);
        Assert.Contains("<Setter Property=\"BorderThickness\" Value=\"1\" />", windowsXaml);
        Assert.Contains("<Setter Property=\"BorderBrush\" Value=\"{ThemeResource ControlStrokeColorDefaultBrush}\" />", windowsXaml);
        Assert.Contains("var controlFillColor = _isLightBackground", windowsCode);
        Assert.Contains("ColorHelper.FromArgb(255, 248, 247, 243)", windowsCode);
        Assert.Contains("ColorHelper.FromArgb(255, 31, 41, 55)", windowsCode);
        Assert.Contains("button.Background = new SolidColorBrush(controlFillColor);", windowsCode);
        Assert.Contains("var controlBorderColor = _isLightBackground", windowsCode);
        Assert.Contains("ColorHelper.FromArgb(255, 119, 115, 106)", windowsCode);
        Assert.Contains("ColorHelper.FromArgb(255, 119, 130, 154)", windowsCode);
        Assert.Contains("button.BorderBrush = new SolidColorBrush(controlBorderColor);", windowsCode);
        Assert.Contains("button.BorderThickness = new Thickness(1);", windowsCode);
        Assert.Contains("var controlTextColor = _isLightBackground", windowsCode);
        Assert.Contains("? Colors.Black", windowsCode);
        Assert.Contains(": Colors.White", windowsCode);
        Assert.Contains("button.Foreground = new SolidColorBrush(controlTextColor);", windowsCode);
        Assert.Contains(".opacity(isEnabled ? 1 : 0.85)", macSource);
    }

    [Fact]
    public void ButtonLabelsAndOutlinesMeetContrastTargetsAcrossThemes()
    {
        var lightSurface = (Red: 238, Green: 236, Blue: 230);
        var lightButtonFill = (Red: 248, Green: 247, Blue: 243);
        var lightButtonOutline = (Red: 119, Green: 115, Blue: 106);
        var darkSurface = (Red: 11, Green: 18, Blue: 32);
        var darkButtonFill = (Red: 31, Green: 41, Blue: 55);
        var darkButtonOutline = (Red: 119, Green: 130, Blue: 154);

        Assert.True(ContrastRatio((0, 0, 0), lightButtonFill) >= 4.5, "Light-mode button labels must meet WCAG AA normal-text contrast.");
        var disabledButtonLabel = CompositeOver((0, 0, 0), lightButtonFill, alpha: 217);
        Assert.True(ContrastRatio(disabledButtonLabel, lightButtonFill) >= 4.5, "Dimmed disabled labels must remain readable.");
        Assert.True(ContrastRatio(lightButtonOutline, lightSurface) >= 3.0, "Light-mode outlines must contrast with the surface.");
        Assert.True(ContrastRatio(lightButtonOutline, lightButtonFill) >= 3.0, "Light-mode outlines must contrast with button fills.");
        Assert.True(ContrastRatio((255, 255, 255), darkButtonFill) >= 4.5, "Dark-mode button labels must meet WCAG AA normal-text contrast.");
        Assert.True(ContrastRatio(darkButtonOutline, darkSurface) >= 3.0, "Dark-mode outlines must contrast with the surface.");
        Assert.True(ContrastRatio(darkButtonOutline, darkButtonFill) >= 3.0, "Dark-mode outlines must contrast with button fills.");
    }

    [Fact]
    public void ToolbarPlacesFullscreenAtTheRightEdgeOnBothPlatforms()
    {
        var windowsXaml = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml")));
        var macSource = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift")));

        Assert.True(
            windowsXaml.IndexOf("x:Name=\"DeleteButton\"", StringComparison.Ordinal) <
            windowsXaml.IndexOf("x:Name=\"FullScreenButton\"", StringComparison.Ordinal));
        Assert.True(
            macSource.IndexOf("Button(action: onDelete)", StringComparison.Ordinal) <
            macSource.IndexOf("Button(action: onFullScreen)", StringComparison.Ordinal));
    }

    [Fact]
    public void PrintShortcutOpensTheDefaultPrinterSettingsWindow()
    {
        var windowCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")));

        Assert.Contains("private async void Print_Invoked", windowCode);
        Assert.Contains("await PrintCurrentPhotoAsync()", windowCode);
        Assert.Contains("private async Task PrintCurrentPhotoAsync()", windowCode);
    }

    [Fact]
    public void EscapeCancelsRenameBeforeClosingTheWindowsApplication()
    {
        var windowCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")));

        var escapeHandlerStart = windowCode.IndexOf("private void Escape_Invoked", StringComparison.Ordinal);
        Assert.True(escapeHandlerStart >= 0);
        var escapeHandler = windowCode[escapeHandlerStart..];
        Assert.Contains("if (_isRenaming)", escapeHandler);
        Assert.Contains("CancelRename();", escapeHandler);
        Assert.Contains("Close();", escapeHandler);

        var renameKeyHandlerStart = windowCode.IndexOf("private async void RenameTextBox_KeyDown", StringComparison.Ordinal);
        Assert.True(renameKeyHandlerStart >= 0);
        var renameKeyHandler = windowCode[renameKeyHandlerStart..];
        Assert.DoesNotContain("VirtualKey.Escape", renameKeyHandler);
    }

    [Fact]
    public void TooltipsShowTheMatchingKeyboardShortcuts()
    {
        var xaml = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml")));

        Assert.Contains("ToolTipService.ToolTip=\"Print Photo (Ctrl+P)\"", xaml);
        Assert.Contains("ToolTipService.ToolTip=\"Rename (Enter / F2)\"", xaml);
        Assert.Contains("ToolTipService.ToolTip=\"Rotate Counter-Clockwise (↑)\"", xaml);
        Assert.Contains("ToolTipService.ToolTip=\"Rotate Clockwise (↓)\"", xaml);
        Assert.Contains("ToolTipService.ToolTip=\"Info (I)\"", xaml);
        Assert.Contains("ToolTipService.ToolTip=\"Crop Photo (C)\"", xaml);
        Assert.Contains("ToolTipService.ToolTip=\"Delete Photo (Del)\"", xaml);
        Assert.Contains("ToolTipService.ToolTip=\"Full Screen (F / F11)\"", xaml);
    }

    [Fact]
    public void MouseWheelOverPhotoIsWiredToZoomOnBothPlatforms()
    {
        var projectRoot = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "../../../../.."));
        var xaml = File.ReadAllText(Path.Combine(projectRoot, "windows/GlassPhotoViewer.WinUI/MainWindow.xaml"));
        var windowsCode = File.ReadAllText(Path.Combine(projectRoot, "windows/GlassPhotoViewer.WinUI/MainWindow.xaml.cs"));
        var macCode = File.ReadAllText(Path.Combine(projectRoot, "OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift"));

        Assert.DoesNotContain("PointerWheelChanged=\"PhotoViewport_PointerWheelChanged\"", xaml);
        Assert.Contains("PointerWheelChangedEvent", windowsCode);
        Assert.Contains("handledEventsToo: true", windowsCode);
        Assert.Contains("Properties.MouseWheelDelta / 120.0", windowsCode);
        Assert.Contains("PhotoZoomBehavior.IsPointerInsideDisplayedImage", windowsCode);
        Assert.Contains("PhotoZoomBehavior.ClampedOffset", windowsCode);
        Assert.DoesNotContain("ClampedAnchorOffset", windowsCode);
        Assert.Contains("let pointInViewport = view.convert(event.locationInWindow, from: nil)", macCode);
        Assert.Contains("onScroll(delta, pointInViewport, viewportSize)", macCode);
        Assert.Contains("ViewportCoordinateView", macCode);
        Assert.Contains("synchronizeViewportBounds()", macCode);
        Assert.Contains("let viewportBounds = CGRect(origin: .zero, size: frame.size)", macCode);
        Assert.Contains("let viewportSize = view.bounds.size", macCode);
        Assert.Contains("PhotoZoomBehavior.clampedOffset", macCode);
        Assert.DoesNotContain("clampedAnchorOffset", macCode);
        Assert.Contains(".overlay(alignment: .topLeading)", macCode);
        Assert.Contains("point: pointInViewport", macCode);
        Assert.Contains("PhotoZoomBehavior.OffsetForPointer", windowsCode);
        Assert.Contains("PhotoZoomBehavior.AdjustedScale", windowsCode);
        Assert.Contains("KeyboardCommandIsBlocked", windowsCode);
        Assert.Contains("CompositeTransform", windowsCode);
        Assert.Contains("ScrollWheelZoomMonitor", macCode);
        Assert.Contains("scrollingDeltaY", macCode);
        Assert.Contains("PhotoZoomBehavior.isPointerInsideDisplayedImage", macCode);
        Assert.Contains("PhotoZoomBehavior.offsetForPointer", macCode);
        Assert.Contains("PhotoZoomBehavior.adjustedScale", macCode);
        Assert.Contains("return consumed ? nil : event", macCode);
        Assert.Contains("vm.currentImage.map { ObjectIdentifier($0) }", macCode);
    }

    [Fact]
    public void MouseDragPansZoomedPhotosOnBothPlatforms()
    {
        var projectRoot = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "../../../../.."));
        var xaml = File.ReadAllText(Path.Combine(projectRoot, "windows/GlassPhotoViewer.WinUI/MainWindow.xaml"));
        var windowsCode = File.ReadAllText(Path.Combine(projectRoot, "windows/GlassPhotoViewer.WinUI/MainWindow.xaml.cs"));
        var macCode = File.ReadAllText(Path.Combine(projectRoot, "OSx/GlassPhotoViewer/GlassPhotoViewerApp.swift"));

        Assert.Contains("PointerPressed=\"PhotoViewport_PointerPressed\"", xaml);
        Assert.Contains("PointerMoved=\"PhotoViewport_PointerMoved\"", xaml);
        Assert.Contains("PointerReleased=\"PhotoViewport_PointerReleased\"", xaml);
        Assert.Contains("PointerCanceled=\"PhotoViewport_PointerCanceled\"", xaml);
        Assert.Contains("PointerCaptureLost=\"PhotoViewport_PointerCaptureLost\"", xaml);
        Assert.Contains("Properties.IsLeftButtonPressed", windowsCode);
        Assert.Contains("PhotoViewport.CapturePointer", windowsCode);
        Assert.Contains("PhotoZoomBehavior.OffsetAfterDrag", windowsCode);
        Assert.Contains("_zoomScale <= PhotoZoomBehavior.MinimumScale", windowsCode);
        Assert.Contains("PhotoZoomBehavior.offsetAfterDrag", macCode);
    }

    [Fact]
    public void WindowsInfoPanelRequestsMacMetadataFields()
    {
        var windowCode = File.ReadAllText(Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../GlassPhotoViewer.WinUI/MainWindow.xaml.cs")));

        foreach (var property in new[]
                 {
                     "System.Image.ColorSpace", "System.Photo.ExposureTime", "System.Photo.FNumber",
                     "System.Photo.ISOSpeed", "System.Photo.FocalLength", "System.Photo.LensModel"
                 })
        {
            Assert.Contains(property, windowCode);
        }
    }

    private static (int Red, int Green, int Blue) CompositeOver(
        (int Red, int Green, int Blue) foreground,
        (int Red, int Green, int Blue) background,
        int alpha)
    {
        var opacity = alpha / 255.0;
        return (
            (int)Math.Round(opacity * foreground.Red + (1 - opacity) * background.Red),
            (int)Math.Round(opacity * foreground.Green + (1 - opacity) * background.Green),
            (int)Math.Round(opacity * foreground.Blue + (1 - opacity) * background.Blue));
    }

    private static double ContrastRatio(
        (int Red, int Green, int Blue) foreground,
        (int Red, int Green, int Blue) background)
    {
        static double RelativeLuminance((int Red, int Green, int Blue) color)
        {
            static double Linearize(int channel)
            {
                var value = channel / 255.0;
                return value <= 0.04045
                    ? value / 12.92
                    : Math.Pow((value + 0.055) / 1.055, 2.4);
            }

            return 0.2126 * Linearize(color.Red)
                + 0.7152 * Linearize(color.Green)
                + 0.0722 * Linearize(color.Blue);
        }

        var foregroundLuminance = RelativeLuminance(foreground);
        var backgroundLuminance = RelativeLuminance(background);
        return (Math.Max(foregroundLuminance, backgroundLuminance) + 0.05)
            / (Math.Min(foregroundLuminance, backgroundLuminance) + 0.05);
    }
}
