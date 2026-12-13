# new Kivy App class

* KivyRepresentable/src/kivy

kivy src from kivy2x have been copies to KivyRepresentable/src/kivy
and you have full freedom to change App / Window
for now just do so we are no longer bound by singleton window
and KivyRepresentable can display as many views it wants each with new app instance.
and should just work in same python instance..

in case of any confusion then this local kivy2x was rewritten to work without SDL since
NucleantUI is the application container, and kivy is just displayed by view in NucleantUI..

# Render Kivy Widget Code directly 
(later phase only focus on the above until i say move on)


# Connect Kivy Texture with RenderTexture
(later phase only focus on the above until i say move on)

idea would be that Swift side can render NucleantUI views to texture
as RenderTexture does, but shares same VkImage as kivy Texture is using 
instead of OpenGL texture (what its already doing)

* NucleantKivyApp/KivyExample1/Sources/KivyExample1/PyOpenWindow.swift
shows how to use PySwiftKit

i guess we just add observation to the class that both has
@Observable
@PyClass

and the renderTexture clossure also accepts same class
but internal thr class have observation tracking
which makes the texture re-render on changes
```swift
tex.render() // when observation tracking trigger
```
and why we need the kivy Texture vkimage shared between it...
AND I REFUSE THAT NUCLEANTUI NEEDS UPDATE...
ITS ALL IN KIVYREPRESENTABLW THE CHANGE MUST HAPPEN..
