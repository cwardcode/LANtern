import LANternKit
import SceneKit
import SwiftUI

struct MeshPreview: UIViewRepresentable {
    let object: ProxyClient.MeshObject

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.backgroundColor = .secondarySystemBackground
        view.scene = scene()
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) { view.scene = scene() }

    func scene() -> SCNScene {
        let scene = SCNScene()
        let vertices = object.vertices.map { SCNVector3($0[0], $0[2], -$0[1]) }
        guard !vertices.isEmpty else { return scene }
        let source = SCNGeometrySource(vertices: vertices)
        let indices = object.triangles.flatMap(\.v).map { UInt32($0) }
        let data = Data(bytes: indices, count: indices.count * MemoryLayout<UInt32>.size)
        let element = SCNGeometryElement(data: data, primitiveType: .triangles, primitiveCount: indices.count / 3,
                                         bytesPerIndex: MemoryLayout<UInt32>.size)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        geometry.firstMaterial?.diffuse.contents = UIColor.systemTeal
        geometry.firstMaterial?.isDoubleSided = true
        let node = SCNNode(geometry: geometry)
        scene.rootNode.addChildNode(node)
        let xs = vertices.map(\.x), ys = vertices.map(\.y), zs = vertices.map(\.z)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 1
        let minY = ys.min() ?? 0, maxY = ys.max() ?? 1
        let minZ = zs.min() ?? 0, maxZ = zs.max() ?? 1
        let center = SCNVector3((minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2)
        let distance = max(maxX - minX, maxY - minY, maxZ - minZ) * 2
        let target = SCNNode(); target.position = center; scene.rootNode.addChildNode(target)
        let camera = SCNNode(); camera.camera = SCNCamera(); camera.position = SCNVector3(center.x + distance, center.y + distance, center.z + distance)
        camera.constraints = [SCNLookAtConstraint(target: target)]; scene.rootNode.addChildNode(camera)
        return scene
    }
}
