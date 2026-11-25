import SwiftUI

/// A single stable WebKit surface now contains the entire workbench. AppKit
/// retains window controls and the standard OS open/save dialogs.
struct WorkspaceView: View {
    @ObservedObject var model:WorkspaceModel
    var body:some View {
        EditorSurface(controller:model.editor)
            .ignoresSafeArea(.container,edges:.top)
            .preferredColorScheme(model.theme.isDark ? .dark:.light)
            .frame(minWidth:820,minHeight:520)
            .onAppear{model.keyboard.start();model.scheduleWorkbenchUpdate()}
    }
}
