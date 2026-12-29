using Godot;

public partial class SaveGame : Node
{
    private const string SavePath = "res://save.json";

    public void Save(Image picture, ConfigFile config)
    {
        using var file = FileAccess.Open(SavePath, FileAccess.ModeFlags.Write); // flagged
        ResourceSaver.Save(new Resource(), "res://slot.tres"); // flagged
        picture.SavePng("res://shot.png"); // flagged
        config.Save("user://settings.cfg");
    }

    public void Load()
    {
        using var file = FileAccess.Open(SavePath, FileAccess.ModeFlags.Read);
    }

    public void Bake()
    {
        if (!OS.HasFeature("editor"))
        {
            return;
        }
        ResourceSaver.Save(new Resource(), "res://baked.tres");
    }

    public void Export(int slot)
    {
        if (Engine.IsEditorHint() && slot > 0) {
            ResourceSaver.Save(new Resource(), "res://a.tres");
        } else {
            ResourceSaver.Save(new Resource(), "res://b.tres"); // flagged
        }
        if (Engine.IsEditorHint())
            return;
        ResourceSaver.Save(new Resource(), "res://c.tres"); // flagged
    }
}
