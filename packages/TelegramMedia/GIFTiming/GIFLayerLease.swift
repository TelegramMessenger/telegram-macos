package struct GIFLayerLease<Layer: AnyObject>: ~Copyable {
    package let layer: Layer
    private let schedule: (@escaping () -> Void) -> Void
    private let flush: (Layer) -> Void
    private let resetTransform: (Layer) -> Void

    package init(
        layer: Layer,
        schedule: @escaping (@escaping () -> Void) -> Void,
        flush: @escaping (Layer) -> Void,
        resetTransform: @escaping (Layer) -> Void
    ) {
        self.layer = layer
        self.schedule = schedule
        self.flush = flush
        self.resetTransform = resetTransform
    }

    deinit {
        schedule { [layer, flush, resetTransform] in
            flush(layer)
            resetTransform(layer)
        }
    }
}
