import Cocoa
import Foundation
import LoomNative
import SceneKit
import SwiftSignalKit

public final class BadgeStarsView: NSView, PremiumDecorationProtocol {
    private let sceneView: SCNView
    private let sceneDisposable = MetaDisposable()
    
    private var leftParticles: SCNNode?
    private var rightParticles: SCNNode?
    
    public override init(frame: CGRect) {
        self.sceneView = SCNView(frame: CGRect(origin: .zero, size: frame.size))
        self.sceneView.backgroundColor = .clear
        super.init(frame: frame)
        wantsLayer = true
        self.layer?.opacity = 0.0
        
        self.addSubview(self.sceneView)
        
        self.sceneDisposable.set(BundledScene.load("badge", apply: { [weak self] scene in
            self?.apply(scene)
        }))
    }
    
    private func apply(_ scene: SCNScene) {
        self.sceneView.scene = scene
        self.leftParticles = scene.rootNode.childNode(withName: "leftParticles", recursively: false)
        self.rightParticles = scene.rootNode.childNode(withName: "rightParticles", recursively: false)
    }

    deinit {
        self.sceneDisposable.dispose()
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public func setVisible(_ visible: Bool) {
        if visible, let leftParticles = self.leftParticles, let rightParticles = self.rightParticles, leftParticles.parent == nil {
            self.sceneView.scene?.rootNode.addChildNode(leftParticles)
            self.sceneView.scene?.rootNode.addChildNode(rightParticles)
        }
        
        self._change(opacity: visible ? 0.6 : 0.0, animated: true, completion: { [weak self] finished in
            if let strongSelf = self, finished && !visible && strongSelf.leftParticles?.parent != nil {
                strongSelf.leftParticles?.removeFromParentNode()
                strongSelf.rightParticles?.removeFromParentNode()
            }
        })
    }
    
    public func resetAnimation() {
    }
    public func startAnimation() {
    }
    
    public override func layout() {
        super.layout()
        self.sceneView.frame = CGRect(origin: .zero, size: frame.size)
    }
}

