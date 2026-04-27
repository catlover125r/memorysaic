import SwiftUI
import UIKit

struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> FitScrollView {
        let imageView = UIImageView(image: image)
        imageView.frame = CGRect(origin: .zero, size: image.size)

        let scrollView = FitScrollView()
        scrollView.delegate = context.coordinator
        scrollView.addSubview(imageView)
        scrollView.contentSize = image.size
        scrollView.backgroundColor = .black
        scrollView.bouncesZoom = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false

        context.coordinator.imageView = imageView

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        tap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(tap)

        return scrollView
    }

    func updateUIView(_ uiView: FitScrollView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let imageView else { return }
            // Keep image centered while zooming
            let dx = max((scrollView.bounds.width  - scrollView.contentSize.width)  / 2, 0)
            let dy = max((scrollView.bounds.height - scrollView.contentSize.height) / 2, 0)
            imageView.center = CGPoint(
                x: scrollView.contentSize.width  / 2 + dx,
                y: scrollView.contentSize.height / 2 + dy
            )
        }

        @objc func handleDoubleTap(_ g: UITapGestureRecognizer) {
            guard let sv = g.view as? UIScrollView else { return }
            if sv.zoomScale > sv.minimumZoomScale {
                sv.setZoomScale(sv.minimumZoomScale, animated: true)
            } else {
                let pt = g.location(in: imageView)
                sv.zoom(to: CGRect(x: pt.x - 50, y: pt.y - 50, width: 100, height: 100), animated: true)
            }
        }
    }
}

// Subclass so we can set zoom-to-fit on first layout, after bounds are known
final class FitScrollView: UIScrollView {
    private var didFit = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !didFit, bounds.width > 0,
              let content = subviews.first, content.bounds.width > 0
        else { return }
        didFit = true

        let fit = min(bounds.width / content.bounds.width,
                      bounds.height / content.bounds.height)
        minimumZoomScale = fit
        maximumZoomScale = max(fit * 15, 3)
        setZoomScale(fit, animated: false)
    }
}
