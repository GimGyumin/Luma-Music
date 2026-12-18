// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Square cropper for playlist cover photos, modelled on the Photos app. The full photo stays on
/// screen: whatever falls outside the square is darkened rather than cut away, and the square
/// carries a rule-of-thirds grid. Drag pans, pinch zooms, and both are limited so the photo always
/// fills the square. "Choose" renders exactly the framed area at roughly 1024 px. iOS only.
struct SquareCropView: View {
    let image: UIImage
    let onCrop: (UIImage) -> Void
    let onCancel: () -> Void

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var livePinch: CGFloat = 1
    @GestureState private var liveDrag: CGSize = .zero
    /// Last measured side of the crop square, kept for the render step outside the geometry reader.
    @State private var measuredSide: CGFloat = 0

    private static let zoomLimit: CGFloat = 8
    private static let targetPixels: CGFloat = 1024

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let side = Self.squareSide(in: proxy.size)
                cropCanvas(size: proxy.size, side: side)
                    .onAppear { measuredSide = side }
                    .onChange(of: side) { _, latest in measuredSide = latest }
            }
            .background(Color.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    LumaToolbarCancelButton { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    LumaToolbarConfirmButton(title: "Choose") { exportCrop() }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Canvas

    private func cropCanvas(size: CGSize, side: CGFloat) -> some View {
        let fitted = fittedSize(forSide: side)
        return ZStack {
            Color.black.ignoresSafeArea()

            // Drawn at full size on purpose: the parts outside the square stay visible under the dimming.
            Image(uiImage: image)
                .resizable()
                .frame(width: fitted.width, height: fitted.height)
                .scaleEffect(zoom * livePinch)
                .offset(x: pan.width + liveDrag.width, y: pan.height + liveDrag.height)

            CropMaskOverlay(canvas: size, side: side)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(adjustGesture(side: side))
    }

    /// Pinch and drag run together; each commits its result, kept within bounds, when it ends.
    private func adjustGesture(side: CGFloat) -> some Gesture {
        let pinch = MagnificationGesture()
            .updating($livePinch) { magnification, state, _ in state = magnification }
            .onEnded { magnification in
                zoom = min(max(zoom * magnification, 1), Self.zoomLimit)
                pan = boundedPan(pan, side: side)
            }
        let drag = DragGesture()
            .updating($liveDrag) { gesture, state, _ in state = gesture.translation }
            .onEnded { gesture in
                let moved = CGSize(width: pan.width + gesture.translation.width,
                                   height: pan.height + gesture.translation.height)
                pan = boundedPan(moved, side: side)
            }
        return pinch.simultaneously(with: drag)
    }

    // MARK: - Geometry

    /// The square leaves a standard margin on each side of the canvas's shorter dimension.
    private static func squareSide(in canvas: CGSize) -> CGFloat {
        let shorter = min(canvas.width, canvas.height)
        return max(0, shorter - LumaSpacing.l * 2)
    }

    /// Unzoomed on-screen size of the photo: its short edge matches the square, the long edge overhangs.
    private func fittedSize(forSide side: CGFloat) -> CGSize {
        let shortEdge = max(min(image.size.width, image.size.height), 1)
        let ratio = side / shortEdge
        return CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
    }

    /// Limits a pan so the zoomed photo still covers every point of the square.
    private func boundedPan(_ proposed: CGSize, side: CGFloat) -> CGSize {
        let fitted = fittedSize(forSide: side)
        let slackX = max(0, (fitted.width * zoom - side) / 2)
        let slackY = max(0, (fitted.height * zoom - side) / 2)
        return CGSize(width: Self.pin(proposed.width, within: slackX),
                      height: Self.pin(proposed.height, within: slackY))
    }

    private static func pin(_ value: CGFloat, within limit: CGFloat) -> CGFloat {
        min(max(value, -limit), limit)
    }

    // MARK: - Render

    @MainActor
    private func exportCrop() {
        let side = measuredSide
        guard side > 0 else {
            onCancel()
            return
        }
        let fitted = fittedSize(forSide: side)
        let framedPhoto = Image(uiImage: image)
            .resizable()
            .frame(width: fitted.width, height: fitted.height)
            .scaleEffect(zoom)
            .offset(pan)
            .frame(width: side, height: side)
            .clipped()
        let renderer = ImageRenderer(content: framedPhoto)
        renderer.scale = max(2, Self.targetPixels / side)
        guard let cropped = renderer.uiImage else {
            onCancel()
            return
        }
        onCrop(cropped)
    }
}

/// Darkens everything outside the crop square, outlines the square and draws its thirds grid.
private struct CropMaskOverlay: View {
    let canvas: CGSize
    let side: CGFloat

    private var window: CGRect {
        CGRect(x: (canvas.width - side) / 2, y: (canvas.height - side) / 2, width: side, height: side)
    }

    var body: some View {
        ZStack {
            // Even-odd fill: the inner rectangle punches a clear hole in the dimming.
            Path { shade in
                shade.addRect(CGRect(origin: .zero, size: canvas))
                shade.addRect(window)
            }
            .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))

            Path(window)
                .stroke(Color.white.opacity(0.9), lineWidth: 1)

            Self.thirdsGrid(in: window)
                .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
        }
    }

    private static func thirdsGrid(in frame: CGRect) -> Path {
        var grid = Path()
        for step in 1...2 {
            let x = frame.minX + frame.width * CGFloat(step) / 3
            grid.move(to: CGPoint(x: x, y: frame.minY))
            grid.addLine(to: CGPoint(x: x, y: frame.maxY))
        }
        for step in 1...2 {
            let y = frame.minY + frame.height * CGFloat(step) / 3
            grid.move(to: CGPoint(x: frame.minX, y: y))
            grid.addLine(to: CGPoint(x: frame.maxX, y: y))
        }
        return grid
    }
}

/// Wraps a freshly picked photo so it can drive `.fullScreenCover(item:)` for the crop screen
/// in both the create-playlist and edit-playlist cover flows.
struct CroppableImage: Identifiable {
    let id = UUID()
    let image: UIImage
}
