import InputDataUI

public enum InstantPageLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("instantPage.instantView", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let presentation = arguments.native("presentation", as: InstantViewWindowPresentation.self) else {
                return nil
            }
            return InstantViewLoomLibrary.make(context: context, presentation: presentation)
        }
    }
}
