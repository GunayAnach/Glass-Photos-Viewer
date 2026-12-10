//
//  GlassPhotoViewerApp.swift
//  Glass Photo Viewer
//
//  Created by Nikunj Singh on 8/22/25.
//
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ImageIO

@main
struct GlassPhotoViewerApp: App {
    @StateObject private var vm = ViewerModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        WindowGroup("Glass Photo Viewer") {
            ContentView()
                .onOpenURL { url in vm.handleOpen(urls: [url]) }
                .environmentObject(vm)
                .onAppear {
                    print("App window appeared")
                    // Handle files opened with the app on launch
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        if let urls = NSApplication.shared.openFileURLs, !urls.isEmpty {
                            vm.handleOpenedFiles(urls)
                        }
                    }
                }
                .frame(minWidth: 800, minHeight: 600)
        }
        .windowStyle(.titleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .handlesExternalEvents(matching: Set(arrayLiteral: "file"))
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open Folder…") { vm.pickFolder() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Print…") { vm.printCurrentImage() }
                    .keyboardShortcut("p", modifiers: .command)
            }
            
            CommandGroup(after: .windowSize) {
                Button("Toggle Full Screen") { vm.toggleFullScreen() }
                    .keyboardShortcut("f", modifiers: [])
            }

            CommandGroup(after: .help) {
                Button("Glass Photo Viewer on GitHub") {
                    NSWorkspace.shared.open(
                        URL(string: "https://github.com/GunayAnach/Glass-Photos-Viewer")!
                    )
                }
            }
        }
        .handlesExternalEvents(matching: Set(arrayLiteral: "file"))
    }
}

private struct WindowFullScreenObserver: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    final class Coordinator {
        var binding: Binding<Bool>
        weak var observedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []

        init(binding: Binding<Bool>) {
            self.binding = binding
        }

        func configure(_ window: NSWindow?) {
            guard let window, observedWindow !== window else { return }
            stopObserving()
            observedWindow = window
            binding.wrappedValue = window.styleMask.contains(.fullScreen)

            let center = NotificationCenter.default
            observers = [
                center.addObserver(
                    forName: NSWindow.didEnterFullScreenNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in self?.binding.wrappedValue = true },
                center.addObserver(
                    forName: NSWindow.didExitFullScreenNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in self?.binding.wrappedValue = false }
            ]
        }

        private func stopObserving() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
        }

        deinit {
            stopObserving()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(binding: $isFullScreen) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            context.coordinator.configure(view.window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.binding = $isFullScreen
        DispatchQueue.main.async {
            context.coordinator.configure(view.window)
        }
    }
}

final class ViewerModel: ObservableObject {
    @Published var files: [URL] = []
    @Published var index = 0
    @Published var fitToWindow = true
    @Published var isLoading = false
    @Published var showInfoSidebar = false
    @Published var isLoadingExif = false
    @Published private(set) var currentImage: NSImage?
    @Published var isRenaming = false
    @Published var renameDraft = ""
    @Published private(set) var isRotating = false
    @Published var isCropping = false
    @Published var cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @Published private(set) var isSavingCrop = false
    
    private var keyMonitor: Any?
    private var isDeleteConfirmationVisible = false
    private let allowed = Set(["jpg","jpeg","png","webp","heic","heif","tiff","gif","bmp","dng","nef","cr2","arw","raf","svg"])
    private let imagePipeline = ImagePipeline()
    private var imageRequestGeneration = 0
    
    // EXIF data for current image
    @Published var currentExifData: [(String, Any)] = []
    
    // Handle files opened with the app
    func handleOpenedFiles(_ urls: [URL]) {
        var imageFiles: [URL] = []
        var folders: [URL] = []
        
        for url in urls {
            if url.hasDirectoryPath {
                folders.append(url)
            } else if isImageFile(url) {
                imageFiles.append(url)
            }
        }
        
        if !imageFiles.isEmpty {
            // If individual files were opened, show them immediately
            DispatchQueue.main.async {
                self.files = imageFiles
                self.index = 0
                self.isLoading = false
                self.requestSelectedImage()
                print("Loaded \(imageFiles.count) individual image files")
            }
            
            // Also load the containing folder in the background for navigation
            let folderURLs = Set(imageFiles.map { $0.deletingLastPathComponent() })
            if let firstFolder = folderURLs.first {
                loadFolderInBackground(firstFolder, selectedFile: imageFiles.first)
            }
        } else if !folders.isEmpty {
            // If folders were opened, load the first one
            loadFolder(folders[0])
        }
    }
    
    // Check if a file is an image
    private func isImageFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return allowed.contains(ext)
    }
    


    // Folder picking
    func pickFolder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { 
            print("Selected folder: \(url.path)")
            loadFolder(url)
        } else {
            print("No folder selected or cancelled")
        }
    }

    func loadFolder(_ dir: URL) {
        print("Loading folder: \(dir.path)")
        isLoading = true
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let contents = try FileManager.default.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )
                
                var imgs: [URL] = []
                for url in contents {
                    // Check if it's a regular file (not a directory)
                    let resourceValues = try url.resourceValues(forKeys: [.isRegularFileKey])
                    if resourceValues.isRegularFile == true {
                        let ext = url.pathExtension.lowercased()
                        if self.allowed.contains(ext) { imgs.append(url) }
                    }
                }
                imgs.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

                print("Found \(imgs.count) images in folder (excluding subdirectories)")
                
                DispatchQueue.main.async {
                    self.files = imgs
                    self.index = 0
                    self.isLoading = false
                    self.requestSelectedImage()
                    print("Folder loaded successfully, files count: \(self.files.count)")
                }
            } catch {
                print("Failed to enumerate directory: \(error)")
                DispatchQueue.main.async {
                    self.isLoading = false
                }
            }
        }
    }
    
    func loadFolderInBackground(_ dir: URL, selectedFile: URL? = nil) {
        print("Loading folder in background: \(dir.path)")
        
        // Direct folder access without sandboxing
        DispatchQueue.global(qos: .utility).async {
            do {
                let contents = try FileManager.default.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )
                
                var imgs: [URL] = []
                for url in contents {
                    // Check if it's a regular file (not a directory)
                    let resourceValues = try url.resourceValues(forKeys: [.isRegularFileKey])
                    if resourceValues.isRegularFile == true {
                        let ext = url.pathExtension.lowercased()
                        if self.allowed.contains(ext) { imgs.append(url) }
                    }
                }
                imgs.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

                print("Found \(imgs.count) images in folder (excluding subdirectories)")
                
                DispatchQueue.main.async {
                    if !imgs.isEmpty, let selectedFile = selectedFile, let fileIndex = imgs.firstIndex(of: selectedFile) {
                        self.files = imgs
                        self.index = fileIndex
                        self.requestSelectedImage()
                        print("Folder loaded successfully, files count: \(self.files.count), current index: \(self.index)")
                    } else {
                        print("Selected file not found in folder or no images found")
                    }
                }
            } catch {
                print("Failed to enumerate directory: \(error)")
            }
        }
    }
    


    // Navigation
    func show(_ i: Int) {
        guard !files.isEmpty else { return }
        cancelCrop()
        index = (i % files.count + files.count) % files.count
        requestSelectedImage()
        preloadExifData()
    }
    
    func toggleInfoSidebar() {
        guard !files.isEmpty else { return }
        showInfoSidebar.toggle()
        if showInfoSidebar {
            // Load EXIF data when opening the sidebar
            loadExifData()
        }
    }
    func next() { show(index + 1) }
    func prev() { show(index - 1) }
    func toggleFit() { fitToWindow.toggle() }

    func rotateClockwise() {
        persistRotation(.clockwise)
    }

    func rotateCounterClockwise() {
        persistRotation(.counterClockwise)
    }

    private func persistRotation(_ direction: FileOperations.RotationDirection) {
        guard !isRotating, let currentURL = files[safe: index],
              currentURL.pathExtension.caseInsensitiveCompare("svg") != .orderedSame else { return }
        isRotating = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FileOperations.rotate(currentURL, direction: direction)
                DispatchQueue.main.async {
                    self.isRotating = false
                    guard self.files[safe: self.index] == currentURL else { return }
                    self.imagePipeline.removeCachedImage(for: currentURL)
                    self.currentImage = nil
                    self.requestSelectedImage()
                    if self.showInfoSidebar { self.loadExifData() }
                }
            } catch {
                DispatchQueue.main.async {
                    self.isRotating = false
                    self.showFileOperationError(error)
                }
            }
        }
    }

    func beginCrop() {
        guard currentImage != nil, !isSavingCrop,
              let currentURL = files[safe: index],
              currentURL.pathExtension.caseInsensitiveCompare("svg") != .orderedSame else { return }
        cancelRenaming()
        fitToWindow = true
        showInfoSidebar = false
        cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        isCropping = true
    }

    func cancelCrop() {
        guard isCropping, !isSavingCrop else { return }
        isCropping = false
    }

    func commitCrop() {
        guard isCropping, !isSavingCrop, let currentURL = files[safe: index] else { return }
        let selection = cropRect
        isSavingCrop = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FileOperations.crop(currentURL, normalizedRect: selection)
                DispatchQueue.main.async {
                    self.isSavingCrop = false
                    self.isCropping = false
                    guard self.files[safe: self.index] == currentURL else { return }
                    self.imagePipeline.removeCachedImage(for: currentURL)
                    self.currentImage = nil
                    self.requestSelectedImage()
                    if self.showInfoSidebar { self.loadExifData() }
                }
            } catch {
                DispatchQueue.main.async {
                    self.isSavingCrop = false
                    self.showFileOperationError(error)
                }
            }
        }
    }

    func beginRenaming() {
        guard let url = files[safe: index] else { return }
        renameDraft = url.deletingPathExtension().lastPathComponent
        isRenaming = true
    }

    func cancelRenaming() {
        isRenaming = false
        renameDraft = ""
    }

    func commitRename() {
        guard let currentURL = files[safe: index] else { return }
        do {
            let renamedURL = try FileOperations.rename(currentURL, toBaseName: renameDraft)
            files[index] = renamedURL
            isRenaming = false
            renameDraft = ""
            if showInfoSidebar { loadExifData() }
        } catch {
            showFileOperationError(error)
        }
    }

    func confirmDeleteCurrentFile() {
        guard let currentURL = files[safe: index] else { return }
        isDeleteConfirmationVisible = true
        defer { isDeleteConfirmationVisible = false }
        let alert = NSAlert()
        alert.messageText = "Move “\(currentURL.lastPathComponent)” to the Trash?"
        alert.informativeText = "You can recover it from the Trash until the Trash is emptied."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            try FileOperations.moveToTrash(currentURL)
            files.remove(at: index)
            if files.isEmpty {
                index = 0
                currentImage = nil
                currentExifData = []
            } else {
                index = min(index, files.count - 1)
                requestSelectedImage()
                preloadExifData()
            }
        } catch {
            showFileOperationError(error)
        }
    }

    private func showFileOperationError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    func toggleFullScreen() {
        NSApp.keyWindow?.toggleFullScreen(nil)
    }
    
    // EXIF Data handling
    func loadExifData() {
        guard !files.isEmpty, let currentURL = files[safe: index] else {
            currentExifData = []
            isLoadingExif = false
            return
        }
        
        isLoadingExif = true
        
        DispatchQueue.global(qos: .userInitiated).async {
            let exifData = self.extractExifData(from: currentURL)
            DispatchQueue.main.async {
                self.currentExifData = exifData
                self.isLoadingExif = false
            }
        }
    }
    
    private func extractExifData(from url: URL) -> [(String, Any)] {
        let basicInfo: [(String, Any)] = FileOperations.basicInfo(for: url).map { ($0.0, $0.1 as Any) }
        guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return basicInfo
        }
        
        guard let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] else {
            return basicInfo
        }
        
        var exifData = basicInfo
        var creationDateString: String?
        var modificationDateString: String?
        
        // Date Taken (first)
        if let exif = properties["{Exif}"] as? [String: Any],
           let dateTimeOriginal = exif["DateTimeOriginal"] as? String {
            exifData.append(("Date Taken", formatExifDate(dateTimeOriginal)))
        }
        
        // Basic file info
        if let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            exifData.append(("File Size", formatFileSize(fileSize)))
        }
        
        if let creationDate = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate {
            creationDateString = formatDate(creationDate)
        }
        
        if let modificationDate = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            modificationDateString = formatDate(modificationDate)
        }
        
        // Image dimensions
        if let width = properties["PixelWidth"] as? Int,
           let height = properties["PixelHeight"] as? Int {
            exifData.append(("Dimensions", "\(width) × \(height)"))
        }
        
        // Color space
        if let colorSpace = properties["ColorSpace"] as? String {
            exifData.append(("Color Space", colorSpace))
        }
        
        // EXIF data
        if let exif = properties["{Exif}"] as? [String: Any] {
            if let exposureTime = exif["ExposureTime"] as? Double {
                exifData.append(("Exposure Time", formatExposureTime(exposureTime)))
            }
            
            if let fNumber = exif["FNumber"] as? Double {
                exifData.append(("F-Number", "f/\(String(format: "%.1f", fNumber))"))
            }
            
            if let iso = exif["ISOSpeedRatings"] as? [Int] {
                exifData.append(("ISO", "\(iso.first ?? 0)"))
            }
            
            if let focalLength = exif["FocalLength"] as? Double {
                exifData.append(("Focal Length", "\(Int(focalLength))mm"))
            }
            
            if let lensModel = exif["LensModel"] as? String {
                exifData.append(("Lens", lensModel))
            }
            
            if let cameraMake = exif["Make"] as? String {
                exifData.append(("Camera Make", cameraMake))
            }
            
            if let cameraModel = exif["Model"] as? String {
                exifData.append(("Camera Model", cameraModel))
            }
        }
        
        // GPS data
        if let gps = properties["{GPS}"] as? [String: Any] {
            if let latitude = gps["Latitude"] as? Double,
               let longitude = gps["Longitude"] as? Double {
                exifData.append(("GPS Coordinates", "\(latitude), \(longitude)"))
            }
        }
        
        // TIFF data
        if let tiff = properties["{TIFF}"] as? [String: Any] {
            if let make = tiff["Make"] as? String {
                exifData.append(("Make", make))
            }
            
            if let model = tiff["Model"] as? String {
                exifData.append(("Model", model))
            }
        }
        
        // Add Modified and Created at the end
        if let modificationDate = modificationDateString {
            exifData.append(("Modified", modificationDate))
        }
        
        if let creationDate = creationDateString {
            exifData.append(("Created", creationDate))
        }
        
        return exifData
    }
    
    private func formatFileSize(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    
    private func formatExifDate(_ dateString: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let date = formatter.date(from: dateString) {
            return formatDate(date)
        }
        return dateString
    }
    
    private func formatExposureTime(_ seconds: Double) -> String {
        if seconds >= 1 {
            return String(format: "%.1fs", seconds)
        } else {
            return "1/\(Int(1/seconds))s"
        }
    }
    
    // Share functionality
    func shareCurrentImage() {
        guard !files.isEmpty, let currentURL = files[safe: index] else { return }
        
        let sharingPicker = NSSharingServicePicker(items: [currentURL])
        
        if let window = NSApp.keyWindow {
            // Calculate center position of the window
            let windowFrame = window.frame
            let centerRect = CGRect(
                x: windowFrame.width / 2 - 100,
                y: windowFrame.height / 2 - 100,
                width: 200,
                height: 200
            )
            
            sharingPicker.show(relativeTo: centerRect, of: window.contentView!, preferredEdge: NSRectEdge.minY)
        }
    }

    func printCurrentImage() {
        guard let image = currentImage else { return }
        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        printInfo.orientation = PhotoPrintLayout.orientation(
            width: Double(image.size.width),
            height: Double(image.size.height)
        ) == .landscape ? .landscape : .portrait
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .fit
        printInfo.scalingFactor = 1

        let imageView = NSImageView(frame: NSRect(origin: .zero, size: image.size))
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        let printOperation = NSPrintOperation(view: imageView, printInfo: printInfo)
        printOperation.showsPrintPanel = true
        printOperation.run()
    }

    // Decode the selected image off the main thread. The generation check keeps
    // a slow, stale request from replacing a newer selection.
    private func requestSelectedImage() {
        guard !files.isEmpty, let selectedURL = files[safe: index] else {
            currentImage = nil
            return
        }

        imageRequestGeneration += 1
        let generation = imageRequestGeneration
        currentImage = imagePipeline.cachedImage(for: selectedURL)

        imagePipeline.request(selectedURL) { [weak self] image in
            guard let self,
                  self.imageRequestGeneration == generation,
                  self.files[safe: self.index] == selectedURL else { return }
            self.currentImage = image
        }

        // The serial decode queue preserves this order: current, next, previous.
        // That prioritizes the next likely navigation target without blocking UI.
        for delta in [1, -1] where files.count > 1 {
            let neighborIndex = (index + delta + files.count) % files.count
            imagePipeline.request(files[neighborIndex]) { _ in }
        }
    }
    
    // Preload EXIF data for current image
    private func preloadExifData() {
        guard !files.isEmpty, let currentURL = files[safe: index] else { return }
        
        DispatchQueue.global(qos: .utility).async {
            let exifData = self.extractExifData(from: currentURL)
            DispatchQueue.main.async {
                // Only update if we're still on the same image
                if self.files[safe: self.index] == currentURL {
                    self.currentExifData = exifData
                }
            }
        }
    }

    // Keyboard handling
    func startKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            let disallowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
            let hasDisallowedModifiers = !e.modifierFlags.intersection(disallowedModifiers).isEmpty
            let command = KeyboardCommand.resolve(
                keyCode: e.keyCode,
                charactersIgnoringModifiers: e.charactersIgnoringModifiers,
                hasDisallowedModifiers: hasDisallowedModifiers,
                isRenaming: self.isRenaming,
                isDeleteConfirmationVisible: self.isDeleteConfirmationVisible
            )
            if command == .exitApplication {
                NSApp.terminate(nil)
                return nil
            }
            if self.isCropping {
                guard !hasDisallowedModifiers else { return e }
                switch e.keyCode {
                case 36, 76:
                    self.commitCrop()
                    return nil
                default:
                    return e
                }
            }
            switch command {
            case .passThrough:
                return e
            case .previous: self.prev(); return nil
            case .next: self.next(); return nil
            case .rotateClockwise: self.rotateClockwise(); return nil
            case .rotateCounterClockwise: self.rotateCounterClockwise(); return nil
            case .toggleFit: self.toggleFit(); return nil
            case .beginRename: self.beginRenaming(); return nil
            case .beginCrop: self.beginCrop(); return nil
            case .toggleInfo: self.toggleInfoSidebar(); return nil
            case .toggleFullScreen: self.toggleFullScreen(); return nil
            case .delete: self.confirmDeleteCurrentFile(); return nil
            case .cancelRename: self.cancelRenaming(); return nil
            case .exitApplication: return nil
            case .unhandled:
                return e
            }
        }
    }
    func stopKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    func handleOpen(urls: [URL]) {
        guard let first = urls.first else { return }

        // Show the selected file immediately (even if folder enumeration fails)
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
        if !isDir.boolValue && FileManager.default.isReadableFile(atPath: first.path) {
            DispatchQueue.main.async {
                self.files = [first]
                self.index = 0
                self.isLoading = false
                self.requestSelectedImage()
                print("Opened single file: \(first.lastPathComponent)")
            }
        }

        // Try to load folder and focus the file
        let folder = isDir.boolValue ? first : first.deletingLastPathComponent()

        // Security-scoped access for sandboxed builds (no-op if not sandboxed)
        var didStart = false
        #if canImport(AppKit)
        didStart = folder.startAccessingSecurityScopedResource()
        #endif
        defer {
            if didStart {
                folder.stopAccessingSecurityScopedResource()
            }
        }

        if isDir.boolValue {
            loadFolder(folder)
        } else {
            loadFolderInBackground(folder, selectedFile: first)
        }
    }
}

private enum ViewerBackgroundPalette {
    static let dark = Color(red: 0.043, green: 0.071, blue: 0.125)
    // Soft warm gray avoids the glare of pure white while keeping dark text clear.
    static let light = Color(red: 238.0 / 255.0, green: 236.0 / 255.0, blue: 230.0 / 255.0)
}

private enum ViewerForegroundPalette {
    static let lightSecondary = Color(red: 82.0 / 255.0, green: 82.0 / 255.0, blue: 82.0 / 255.0)
    static let lightDestructive = Color(red: 180.0 / 255.0, green: 35.0 / 255.0, blue: 24.0 / 255.0)
    static let lightSuccess = Color(red: 27.0 / 255.0, green: 94.0 / 255.0, blue: 32.0 / 255.0)
    static let lightAccent = Color(red: 0.0, green: 83.0 / 255.0, blue: 164.0 / 255.0)

    static func primary(_ isLightBackground: Bool) -> Color {
        isLightBackground ? .black : .white
    }

    static func secondary(_ isLightBackground: Bool) -> Color {
        isLightBackground ? lightSecondary : Color.white.opacity(0.78)
    }

    static func destructive(_ isLightBackground: Bool) -> Color {
        isLightBackground ? lightDestructive : .red
    }

    static func success(_ isLightBackground: Bool) -> Color {
        isLightBackground ? lightSuccess : .green
    }

    static func accent(_ isLightBackground: Bool) -> Color {
        isLightBackground ? lightAccent : .blue
    }
}

private enum ViewerControlPalette {
    static let lightFill = Color(red: 248.0 / 255.0, green: 247.0 / 255.0, blue: 243.0 / 255.0)
    static let lightOutline = Color(red: 119.0 / 255.0, green: 115.0 / 255.0, blue: 106.0 / 255.0)
    static let darkFill = Color(red: 31.0 / 255.0, green: 41.0 / 255.0, blue: 55.0 / 255.0)
    static let darkOutline = Color(red: 119.0 / 255.0, green: 130.0 / 255.0, blue: 154.0 / 255.0)
}

private struct ViewerControlButtonStyle: ButtonStyle {
    let isLightBackground: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return configuration.label
            .opacity(isEnabled ? 1 : 0.85)
            .background {
                shape.fill(isLightBackground ? ViewerControlPalette.lightFill : ViewerControlPalette.darkFill)
            }
            .overlay {
                shape.stroke(
                    isLightBackground ? ViewerControlPalette.lightOutline : ViewerControlPalette.darkOutline,
                    lineWidth: 1
                )
            }
            .overlay {
                shape.fill(isLightBackground ? Color.black.opacity(0.06) : Color.white.opacity(0.08))
                    .opacity(configuration.isPressed ? 1 : 0)
            }
    }
}

struct ContentView: View {
    @EnvironmentObject var vm: ViewerModel
    @State private var isLightBackground = false
    var body: some View {
        ZStack {
            (isLightBackground ? ViewerBackgroundPalette.light : ViewerBackgroundPalette.dark).ignoresSafeArea()
            
            if vm.files.isEmpty {
                VStack(spacing: 20) {
                    // Use app icon instead of blue logo
                    Group {
                        if let appIcon = NSImage(named: "AppIcon") {
                            Image(nsImage: appIcon)
                                .resizable()
                                .frame(width: 80, height: 80)
                                .cornerRadius(16)
                        } else {
                            // Fallback to system icon if AppIcon not found
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 60))
                                .foregroundStyle(ViewerForegroundPalette.accent(isLightBackground))
                        }
                    }
                    
                    Text("Glass Photo Viewer")
                        .font(.largeTitle)
                        .fontWeight(.light)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                    
                    VStack(spacing: 12) {
                        Button("Open Folder…") { vm.pickFolder() }
                            .keyboardShortcut("o", modifiers: .command)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                }
                .frame(maxWidth: 400)
                .padding(40)
            } else if vm.isLoading {
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.5)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                    Text("Loading photos...")
                        .font(.title3)
                        .foregroundStyle(ViewerForegroundPalette.secondary(isLightBackground))
                }
            } else {
                Viewer(isLightBackground: $isLightBackground)
            }
        }
        .onAppear {
            print("ContentView appeared")
            print("Files count: \(vm.files.count)")
            print("Is loading: \(vm.isLoading)")
            vm.startKeyMonitor()
            
            // Listen for files opened with the app
            NotificationCenter.default.addObserver(
                forName: .filesOpened,
                object: nil,
                queue: .main
            ) { notification in
                if let urls = notification.object as? [URL] {
                    print("Received files opened notification: \(urls.count) files")
                    vm.handleOpenedFiles(urls)
                }
            }
        }
        .onChange(of: vm.files.count) { _, count in
            print("Files count changed to: \(count)")
        }
        .onChange(of: vm.isLoading) { _, loading in
            print("Loading state changed to: \(loading)")
        }
        .onDisappear { vm.stopKeyMonitor() }
        .preferredColorScheme(isLightBackground ? .light : .dark)
    }
}

private struct ScrollWheelZoomMonitor: NSViewRepresentable {
    typealias NSViewType = ViewportCoordinateView

    let onScroll: (CGFloat, CGPoint, CGSize) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(onScroll: onScroll)
    }

    func makeNSView(context: Context) -> ViewportCoordinateView {
        let view = ViewportCoordinateView()
        context.coordinator.view = view
        context.coordinator.installMonitor()
        return view
    }

    func updateNSView(_ nsView: ViewportCoordinateView, context: Context) {
        context.coordinator.onScroll = onScroll
        nsView.synchronizeViewportBounds()
    }

    static func dismantleNSView(_ nsView: ViewportCoordinateView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    final class Coordinator {
        weak var view: ViewportCoordinateView?
        var onScroll: (CGFloat, CGPoint, CGSize) -> Bool
        private var monitor: Any?

        init(onScroll: @escaping (CGFloat, CGPoint, CGSize) -> Bool) {
            self.onScroll = onScroll
        }

        func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self,
                      let view = self.view,
                      let window = view.window,
                      let eventWindow = event.window,
                      eventWindow === window else { return event }

                view.synchronizeViewportBounds()
                let pointInViewport = view.convert(event.locationInWindow, from: nil)
                let viewportSize = view.bounds.size
                let viewportBounds = CGRect(origin: .zero, size: viewportSize)
                guard viewportBounds.contains(pointInViewport) else { return event }

                let delta = event.hasPreciseScrollingDeltas
                    ? event.scrollingDeltaY / 10
                    : (event.scrollingDeltaY > 0 ? 1 : (event.scrollingDeltaY < 0 ? -1 : 0))
                guard delta != 0 else { return event }
                let consumed = self.onScroll(delta, pointInViewport, viewportSize)
                return consumed ? nil : event
            }
        }

        func removeMonitor() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    final class ViewportCoordinateView: NSView {
        override var isFlipped: Bool { true }

        func synchronizeViewportBounds() {
            let viewportBounds = CGRect(origin: .zero, size: frame.size)
            if bounds != viewportBounds {
                bounds = viewportBounds
            }
        }

        override func layout() {
            super.layout()
            synchronizeViewportBounds()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct Viewer: View {
    @EnvironmentObject var vm: ViewerModel
    @Binding var isLightBackground: Bool
    @State private var isFullScreen = false
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    
    var body: some View {
        HStack(spacing: 0) {
            // Main content area
            VStack(spacing: 0) {
                // Top header (only visible when not in fullscreen)
                if !isFullScreen {
                    TopHeader(
                        imageName: vm.files[safe: vm.index]?.lastPathComponent ?? "",
                        currentIndex: vm.index,
                        totalCount: vm.files.count,
                        isRenaming: vm.isRenaming,
                        isCropping: vm.isCropping,
                        isLightBackground: isLightBackground,
                        renameText: $vm.renameDraft,
                        onRenameStart: { vm.beginRenaming() },
                        onRenameCommit: { vm.commitRename() },
                        onRenameCancel: { vm.cancelRenaming() },
                        onCropStart: { vm.beginCrop() },
                        onCropCommit: { vm.commitCrop() },
                        onRotateCounterClockwise: { vm.rotateCounterClockwise() },
                        onRotateClockwise: { vm.rotateClockwise() },
                        onDelete: { vm.confirmDeleteCurrentFile() },
                        onFullScreen: {
                            isFullScreen = true
                            vm.toggleFullScreen()
                        },
                        onInfoToggle: { vm.toggleInfoSidebar() },
                        onShare: { vm.shareCurrentImage() },
                        onToggleBackground: { isLightBackground.toggle() }
                    )
                }
                
                // Main image view
                GeometryReader { geo in
                    if let nsimg = vm.currentImage {
                        let imageView = Image(nsImage: nsimg).interpolation(.high).antialiased(true)
                        ZStack {
                        Group {
                            if vm.fitToWindow {
                                imageView.resizable().scaledToFit()
                                    .frame(maxWidth: geo.size.width, maxHeight: geo.size.height)
                                    .scaleEffect(scale)
                                    .offset(offset)
                                    .clipped() // Prevent image from extending beyond bounds
                                    .gesture(
                                        SimultaneousGesture(
                                            MagnificationGesture()
                                                .onChanged { value in
                                                    let delta = value / lastScale
                                                    lastScale = value
                                                    scale = min(max(scale * delta, 0.5), 5.0)
                                                }
                                                .onEnded { _ in
                                                    lastScale = 1.0
                                                    // Snap to bounds if zoomed out too much
                                                    if scale < 1.0 {
                                                        withAnimation(.easeOut(duration: 0.3)) {
                                                            scale = 1.0
                                                            offset = .zero
                                                        }
                                                    }
                                                },
                                            DragGesture()
                                                .onChanged { value in
                                                    if scale > 1.0 {
                                                        offset = pannedOffset(
                                                            translation: value.translation,
                                                            imageSize: nsimg.size,
                                                            viewportSize: geo.size
                                                        )
                                                    }
                                                }
                                                .onEnded { _ in
                                                    lastOffset = offset
                                                    // Constrain panning to image bounds
                                                    constrainOffsetToBounds(imageSize: nsimg.size, viewSize: geo.size)
                                                }
                                        )
                                    )
                                    .onTapGesture(count: 2) { 
                                        withAnimation(.easeInOut(duration: 0.3)) {
                                            if scale > 1.0 {
                                                scale = 1.0
                                                offset = .zero
                                                lastOffset = .zero
                                            } else {
                                                scale = 2.0
                                            }
                                        }
                                    }
                                    .onTapGesture(count: 1) {
                                        // Single tap to reset zoom when zoomed in
                                        if scale > 1.0 {
                                            withAnimation(.easeInOut(duration: 0.3)) {
                                                scale = 1.0
                                                offset = .zero
                                                lastOffset = .zero
                                            }
                                        }
                                    }
                            } else {
                                ScrollView([.horizontal, .vertical]) {
                                    imageView.resizable().aspectRatio(contentMode: .fit).fixedSize()
                                        .scaleEffect(scale)
                                        .offset(offset)
                                        .clipped() // Prevent image from extending beyond bounds
                                        .gesture(
                                            SimultaneousGesture(
                                                MagnificationGesture()
                                                    .onChanged { value in
                                                        let delta = value / lastScale
                                                        lastScale = value
                                                        scale = min(max(scale * delta, 0.5), 5.0)
                                                    }
                                                    .onEnded { _ in
                                                        lastScale = 1.0
                                                    },
                                                DragGesture()
                                                    .onChanged { value in
                                                        if scale > 1.0 {
                                                            offset = pannedOffset(
                                                                translation: value.translation,
                                                                imageSize: nsimg.size,
                                                                viewportSize: geo.size
                                                            )
                                                        }
                                                    }
                                                    .onEnded { _ in
                                                        lastOffset = offset
                                                    }
                                            )
                                        )
                                        .onTapGesture(count: 2) { 
                                            withAnimation(.easeInOut(duration: 0.3)) {
                                                if scale > 1.0 {
                                                    scale = 1.0
                                                    offset = .zero
                                                    lastOffset = .zero
                                                } else {
                                                    scale = 2.0
                                                }
                                            }
                                        }
                                        .onTapGesture(count: 1) {
                                            // Single tap to reset zoom when zoomed in
                                            if scale > 1.0 {
                                                withAnimation(.easeInOut(duration: 0.3)) {
                                                    scale = 1.0
                                                    offset = .zero
                                                    lastOffset = .zero
                                                }
                                            }
                                        }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .help("Scroll to zoom; drag to pan when zoomed")
                        .gesture(DragGesture(minimumDistance: 20).onEnded { value in
                            // Only handle navigation gestures when not zoomed in
                            if scale <= 1.0 && !vm.isCropping {
                                if value.translation.width < 0 { vm.next() }
                                if value.translation.width > 0 { vm.prev() }
                            }
                        })
                        .overlay(alignment: .topLeading) {
                            ScrollWheelZoomMonitor { scrollDelta, pointInViewport, viewportSize in
                                guard !vm.isCropping, !vm.isRenaming,
                                      PhotoZoomBehavior.isPointerInsideDisplayedImage(
                                        point: pointInViewport,
                                        imageSize: nsimg.size,
                                        viewportSize: viewportSize,
                                        scale: scale,
                                        offset: offset,
                                        fitToWindow: vm.fitToWindow
                                      ) else { return false }

                                let updatedScale = PhotoZoomBehavior.adjustedScale(
                                    current: scale,
                                    scrollDelta: scrollDelta
                                )
                                guard updatedScale != scale else { return false }

                                if updatedScale <= PhotoZoomBehavior.minimumScale {
                                    withAnimation(.easeOut(duration: 0.08)) {
                                        scale = updatedScale
                                        offset = .zero
                                        lastOffset = .zero
                                        lastScale = 1.0
                                    }
                                } else {
                                    let updatedOffset = CGSize(
                                        width: PhotoZoomBehavior.offsetForPointer(
                                            currentOffset: offset.width,
                                            currentScale: scale,
                                            updatedScale: updatedScale,
                                            pointerPosition: pointInViewport.x,
                                            viewportCenter: viewportSize.width / 2
                                        ),
                                        height: PhotoZoomBehavior.offsetForPointer(
                                            currentOffset: offset.height,
                                            currentScale: scale,
                                            updatedScale: updatedScale,
                                            pointerPosition: pointInViewport.y,
                                            viewportCenter: viewportSize.height / 2
                                        )
                                    )
                                    let baseScale = vm.fitToWindow
                                        ? min(viewportSize.width / nsimg.size.width, viewportSize.height / nsimg.size.height)
                                        : 1
                                    let displayedSize = CGSize(
                                        width: nsimg.size.width * baseScale * updatedScale,
                                        height: nsimg.size.height * baseScale * updatedScale
                                    )
                                    let anchoredOffset = CGSize(
                                        width: PhotoZoomBehavior.clampedOffset(
                                            updatedOffset.width,
                                            viewportSize: viewportSize.width,
                                            displayedImageSize: displayedSize.width
                                        ),
                                        height: PhotoZoomBehavior.clampedOffset(
                                            updatedOffset.height,
                                            viewportSize: viewportSize.height,
                                            displayedImageSize: displayedSize.height
                                        )
                                    )
                                    withAnimation(.easeOut(duration: 0.08)) {
                                        scale = updatedScale
                                        offset = anchoredOffset
                                        lastOffset = anchoredOffset
                                    }
                                }
                                return true
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }

                            if vm.isCropping {
                                CropOverlay(
                                    imageSize: nsimg.size,
                                    containerSize: geo.size,
                                    isLightBackground: isLightBackground,
                                    normalizedRect: $vm.cropRect
                                )
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                
                // Zoom indicator (only show when zoomed in)
                if scale > 1.0 {
                    HStack {
                        Spacer()
                        Text("\(Int(scale * 100))%")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial)
                            .cornerRadius(8)
                            .padding(.trailing, 16)
                            .padding(.bottom, 16)
                    }
                }
            }
            
            // Info sidebar
            if vm.showInfoSidebar {
                InfoSidebar(
                    exifData: vm.currentExifData,
                    isLoading: vm.isLoadingExif,
                    isLightBackground: isLightBackground,
                    onPrint: { vm.printCurrentImage() },
                    onClose: { vm.showInfoSidebar = false }
                )
                .frame(width: 300)
                .transition(.move(edge: .trailing))
            }
        }
        .background(isLightBackground ? ViewerBackgroundPalette.light : ViewerBackgroundPalette.dark)
        .background(WindowFullScreenObserver(isFullScreen: $isFullScreen))
        .onChange(of: vm.files[safe: vm.index]) {
            resetZoom()
        }
        .onChange(of: vm.currentImage.map { ObjectIdentifier($0) }) {
            resetZoom()
        }
        .onChange(of: vm.isCropping) { _, cropping in
            if cropping {
                scale = 1.0
                offset = .zero
                lastOffset = .zero
                lastScale = 1.0
            }
        }

    }
    
    private func resetZoom() {
        withAnimation(.easeOut(duration: 0.2)) {
            scale = PhotoZoomBehavior.minimumScale
            offset = .zero
            lastOffset = .zero
            lastScale = 1.0
        }
    }

    private func constrainOffsetToBounds(imageSize: NSSize, viewSize: CGSize) {
        guard imageSize.width > 0, imageSize.height > 0 else { return }
        let fitScale = vm.fitToWindow
            ? min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
            : 1
        let scaledImageSize = CGSize(
            width: imageSize.width * fitScale * scale,
            height: imageSize.height * fitScale * scale
        )
        
        withAnimation(.easeOut(duration: 0.3)) {
            offset = CGSize(
                width: PhotoZoomBehavior.clampedOffset(
                    offset.width,
                    viewportSize: viewSize.width,
                    displayedImageSize: scaledImageSize.width
                ),
                height: PhotoZoomBehavior.clampedOffset(
                    offset.height,
                    viewportSize: viewSize.height,
                    displayedImageSize: scaledImageSize.height
                )
            )
            lastOffset = offset
        }
    }

    private func pannedOffset(translation: CGSize, imageSize: NSSize, viewportSize: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let baseScale = vm.fitToWindow
            ? min(viewportSize.width / imageSize.width, viewportSize.height / imageSize.height)
            : 1
        let displayedSize = CGSize(
            width: imageSize.width * baseScale * scale,
            height: imageSize.height * baseScale * scale
        )
        return CGSize(
            width: PhotoZoomBehavior.offsetAfterDrag(
                currentOffset: lastOffset.width,
                dragDelta: translation.width,
                viewportSize: viewportSize.width,
                displayedImageSize: displayedSize.width
            ),
            height: PhotoZoomBehavior.offsetAfterDrag(
                currentOffset: lastOffset.height,
                dragDelta: translation.height,
                viewportSize: viewportSize.height,
                displayedImageSize: displayedSize.height
            )
        )
    }
}

struct CropOverlay: View {
    private enum Corner: CaseIterable, Hashable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    let imageSize: NSSize
    let containerSize: CGSize
    let isLightBackground: Bool
    @Binding var normalizedRect: CGRect
    @State private var gestureStart: CGRect?

    private var imageFrame: CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (containerSize.width - size.width) / 2,
            y: (containerSize.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    private var selectionFrame: CGRect {
        CGRect(
            x: imageFrame.minX + normalizedRect.minX * imageFrame.width,
            y: imageFrame.minY + normalizedRect.minY * imageFrame.height,
            width: normalizedRect.width * imageFrame.width,
            height: normalizedRect.height * imageFrame.height
        )
    }

    var body: some View {
        let selection = selectionFrame
        ZStack(alignment: .topLeading) {
            dimmingRect(CGRect(x: imageFrame.minX, y: imageFrame.minY,
                               width: imageFrame.width, height: max(0, selection.minY - imageFrame.minY)))
            dimmingRect(CGRect(x: imageFrame.minX, y: selection.maxY,
                               width: imageFrame.width, height: max(0, imageFrame.maxY - selection.maxY)))
            dimmingRect(CGRect(x: imageFrame.minX, y: selection.minY,
                               width: max(0, selection.minX - imageFrame.minX), height: selection.height))
            dimmingRect(CGRect(x: selection.maxX, y: selection.minY,
                               width: max(0, imageFrame.maxX - selection.maxX), height: selection.height))

            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .overlay(Rectangle().stroke(isLightBackground ? Color.black : Color.white, lineWidth: 2))
                .frame(width: selection.width, height: selection.height)
                .position(x: selection.midX, y: selection.midY)
                .gesture(moveGesture)

            ForEach(Corner.allCases, id: \.self) { corner in
                Circle()
                    .fill(isLightBackground ? Color.black : Color.white)
                    .overlay(Circle().stroke(isLightBackground ? Color.white.opacity(0.85) : Color.black.opacity(0.65), lineWidth: 1))
                    .frame(width: 16, height: 16)
                    .position(handlePosition(corner, in: selection))
                    .gesture(resizeGesture(corner))
            }
        }
        .frame(width: containerSize.width, height: containerSize.height)
    }

    @ViewBuilder
    private func dimmingRect(_ rect: CGRect) -> some View {
        Rectangle()
            .fill(Color.black.opacity(0.55))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
    }

    private func handlePosition(_ corner: Corner, in rect: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    private var moveGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                let start = gestureStart ?? normalizedRect
                if gestureStart == nil { gestureStart = start }
                var moved = start
                moved.origin.x = min(max(0, start.minX + value.translation.width / imageFrame.width), 1 - start.width)
                moved.origin.y = min(max(0, start.minY + value.translation.height / imageFrame.height), 1 - start.height)
                normalizedRect = moved
            }
            .onEnded { _ in gestureStart = nil }
    }

    private func resizeGesture(_ corner: Corner) -> some Gesture {
        DragGesture()
            .onChanged { value in
                let start = gestureStart ?? normalizedRect
                if gestureStart == nil { gestureStart = start }
                let dx = value.translation.width / imageFrame.width
                let dy = value.translation.height / imageFrame.height
                let minimum: CGFloat = 0.05
                var left = start.minX
                var right = start.maxX
                var top = start.minY
                var bottom = start.maxY

                switch corner {
                case .topLeft:
                    left = min(max(0, start.minX + dx), start.maxX - minimum)
                    top = min(max(0, start.minY + dy), start.maxY - minimum)
                case .topRight:
                    right = max(min(1, start.maxX + dx), start.minX + minimum)
                    top = min(max(0, start.minY + dy), start.maxY - minimum)
                case .bottomLeft:
                    left = min(max(0, start.minX + dx), start.maxX - minimum)
                    bottom = max(min(1, start.maxY + dy), start.minY + minimum)
                case .bottomRight:
                    right = max(min(1, start.maxX + dx), start.minX + minimum)
                    bottom = max(min(1, start.maxY + dy), start.minY + minimum)
                }
                normalizedRect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            }
            .onEnded { _ in gestureStart = nil }
    }
}

struct TopHeader: View {
    let imageName: String
    let currentIndex: Int
    let totalCount: Int
    let isRenaming: Bool
    let isCropping: Bool
    let isLightBackground: Bool
    @Binding var renameText: String
    let onRenameStart: () -> Void
    let onRenameCommit: () -> Void
    let onRenameCancel: () -> Void
    let onCropStart: () -> Void
    let onCropCommit: () -> Void
    let onRotateCounterClockwise: () -> Void
    let onRotateClockwise: () -> Void
    let onDelete: () -> Void
    let onFullScreen: () -> Void
    let onInfoToggle: () -> Void
    let onShare: () -> Void
    let onToggleBackground: () -> Void
    @FocusState private var renameFieldFocused: Bool

    private var isSVG: Bool {
        URL(fileURLWithPath: imageName).pathExtension.caseInsensitiveCompare("svg") == .orderedSame
    }

    var body: some View {
        HStack {
            // Image name and counter on the left
            HStack(spacing: 8) {
                if isRenaming {
                    HStack(spacing: 3) {
                        TextField("File name", text: $renameText)
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 180, maxWidth: 420)
                            .focused($renameFieldFocused)
                            .onSubmit(onRenameCommit)
                            .onExitCommand(perform: onRenameCancel)
                        let fileExtension = URL(fileURLWithPath: imageName).pathExtension
                        if !fileExtension.isEmpty {
                            Text(".\(fileExtension)")
                                .font(.headline)
                                .foregroundStyle(ViewerForegroundPalette.secondary(isLightBackground))
                        }
                    }
                } else {
                    Text(imageName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onRenameStart)
                        .help("Rename (Enter / F2)")
                }
                
                if totalCount > 1 {
                    Text("(\(currentIndex + 1)/\(totalCount))")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial)
                        .cornerRadius(6)
                }
            }
            
            Spacer()
            
            // Action buttons on the right
            HStack(spacing: 8) {
                Button {
                    isRenaming ? onRenameCommit() : onRenameStart()
                } label: {
                    Text(isRenaming ? "Done" : "Rename")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help(isRenaming ? "Finish Rename (Enter)" : "Rename (Enter / F2)")
                .disabled(isCropping)

                Button(action: onToggleBackground) {
                    Image(systemName: isLightBackground ? "moon.fill" : "sun.max.fill")
                        .font(.title3)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help(isLightBackground ? "Use dark interface theme" : "Use light interface theme")
                .accessibilityLabel(isLightBackground ? "Use dark interface theme" : "Use light interface theme")
                .disabled(isCropping)

                Button(action: isCropping ? onCropCommit : onCropStart) {
                    Image(systemName: isCropping ? "checkmark" : "crop")
                        .font(.title2)
                        .foregroundStyle(isCropping
                            ? ViewerForegroundPalette.success(isLightBackground)
                            : ViewerForegroundPalette.primary(isLightBackground))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help(isCropping ? "Apply Crop (Return)" : "Crop Photo (C)")
                .disabled(isSVG)

                Button(action: onRotateCounterClockwise) {
                    Image(systemName: "rotate.left")
                        .font(.title2)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help("Rotate Counter-Clockwise (↑)")
                .disabled(isCropping || isSVG)

                Button(action: onRotateClockwise) {
                    Image(systemName: "rotate.right")
                        .font(.title2)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help("Rotate Clockwise (↓)")
                .disabled(isCropping || isSVG)

                // Info button
                Button(action: onInfoToggle) {
                    Image(systemName: "info.circle")
                        .font(.title2)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help("Info (I)")
                .disabled(isCropping)
                
                // Share button
                Button(action: onShare) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.title2)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help("Share Image")
                .disabled(isCropping)
                
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.title2)
                        .foregroundStyle(ViewerForegroundPalette.destructive(isLightBackground))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help("Delete Photo (Del)")
                .disabled(isCropping)

                // Fullscreen is the rightmost toolbar action.
                Button(action: onFullScreen) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.title2)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
                .help("Full Screen (F / F11)")
                .disabled(isCropping)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(isLightBackground ? ViewerBackgroundPalette.light : ViewerBackgroundPalette.dark.opacity(0.94))
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(.separator),
            alignment: .bottom
        )
        .onChange(of: isRenaming) { _, renaming in
            if renaming {
                DispatchQueue.main.async { renameFieldFocused = true }
            }
        }
    }
}

struct HUD: View {
    let url: URL; let index: Int; let total: Int
    let isLightBackground: Bool
    var body: some View {
        HStack(spacing: 12) {
            Text("\(index)/\(total)")
                .fontWeight(.medium)
                .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
            Text(url.lastPathComponent)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
            Spacer()
            Text("← / → navigate • Space fit • F full screen • Esc exit")
                .foregroundStyle(ViewerForegroundPalette.secondary(isLightBackground))
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding(16)
    }
}

// Helpers
extension Collection { subscript(safe i: Index) -> Element? { indices.contains(i) ? self[i] : nil } }

extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        return Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

// Extension to handle file opening
extension NSApplication {
    var openFileURLs: [URL]? {
        guard let delegate = delegate as? AppDelegate else { return nil }
        return delegate.openedFileURLs
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var openedFileURLs: [URL]?
    private let windowFrameTracker = WindowPersistence.Tracker()
    private var keyWindowObserver: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            self?.configureMainWindow(window)
        }
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        print("App delegate finished launching")
        // Ensure the main window is visible
        DispatchQueue.main.async {
            let application = NSApplication.shared
            if let window = WindowPersistence.preferredWindow(
                keyWindow: application.keyWindow,
                mainWindow: application.mainWindow,
                windows: application.windows
            ) {
                self.configureMainWindow(window)
                window.makeKeyAndOrderFront(nil)
                application.activate(ignoringOtherApps: true)
                print("Window made key and ordered front")
            } else {
                print("No windows found")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyWindowObserver {
            NotificationCenter.default.removeObserver(keyWindowObserver)
        }
    }

    private func configureMainWindow(_ window: NSWindow) {
        guard window.level == .normal, window.styleMask.contains(.titled) else { return }
        windowFrameTracker.configure(window)
    }
    
    func application(_ application: NSApplication, open urls: [URL]) {
        openedFileURLs = urls
        NotificationCenter.default.post(name: .filesOpened, object: urls)
    }
    
    func application(_ application: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        openedFileURLs = [url]
        NotificationCenter.default.post(name: .filesOpened, object: [url])
        return true
    }
}

extension Notification.Name {
    static let filesOpened = Notification.Name("filesOpened")
}

// ---- Previews (inject env object!) ----
#Preview {
    ContentView().environmentObject(ViewerModel())
}

struct InfoSidebar: View {
    let exifData: [(String, Any)]
    let isLoading: Bool
    let isLightBackground: Bool
    let onPrint: () -> Void
    let onClose: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("Image Info")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                
                Spacer()
                
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.title3)
                        .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(isLightBackground ? ViewerBackgroundPalette.light : ViewerBackgroundPalette.dark.opacity(0.94))
            .overlay(
                Rectangle()
                    .frame(height: 1)
                    .foregroundStyle(.separator),
                alignment: .bottom
            )

            Button(action: onPrint) {
                Label("Print", systemImage: "printer")
                    .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(ViewerControlButtonStyle(isLightBackground: isLightBackground))
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .help("Print Photo (⌘P)")
            
            // Content
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if isLoading {
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.2)
                                .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                            
                            Text("Loading metadata...")
                                .font(.headline)
                                .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    } else if exifData.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "photo")
                                .font(.system(size: 40))
                                .foregroundStyle(ViewerForegroundPalette.secondary(isLightBackground))
                            
                            Text("No metadata available")
                                .font(.headline)
                                .foregroundStyle(ViewerForegroundPalette.secondary(isLightBackground))
                            
                            Text("This image doesn't contain EXIF data or metadata information.")
                                .font(.caption)
                                .foregroundStyle(ViewerForegroundPalette.secondary(isLightBackground))
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    } else {
                        ForEach(Array(exifData.enumerated()), id: \.offset) { index, item in
                            InfoRow(title: item.0, value: "\(item.1)", isLightBackground: isLightBackground)
                        }
                    }
                }
                .padding(16)
            }
        }
        .background(isLightBackground ? ViewerBackgroundPalette.light : ViewerBackgroundPalette.dark)
        .overlay(
            Rectangle()
                .frame(width: 1)
                .foregroundStyle(.separator),
            alignment: .leading
        )
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    let isLightBackground: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(ViewerForegroundPalette.secondary(isLightBackground))
                .textCase(.uppercase)
            
            Text(value)
                .font(.body)
                .foregroundStyle(ViewerForegroundPalette.primary(isLightBackground))
                .lineLimit(nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}



