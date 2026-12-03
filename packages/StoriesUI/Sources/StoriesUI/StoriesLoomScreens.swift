import InputDataUI

public enum StoriesLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("stories.stealthmode", bundle: .module) { context, _ in
            StoryStealthModeLoomLibrary.make(context: context)
        }
    }
}
