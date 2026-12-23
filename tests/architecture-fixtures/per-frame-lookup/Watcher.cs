using Godot;

public partial class Watcher : Node2D
{
    private int _count;

    public override void _Ready() => _count = GetNodeOrNull<Node>("A") is null ? 0 : 1;

    public override void _Process(double delta)
    {
        GetNodeOrNull<Node>("A"); // flagged
        GetTree().GetFirstNodeInGroup("p"); // flagged
        GetTree().GetNodesInGroup("p"); // flagged
        FindChildren("*"); // flagged
        GD.Print($"{{ {GetNode<Label>("Score").Text} }}"); // flagged
        GD.Print("a // b"); GetNode("A"); // flagged
        _count++; // was: GetNode("X")
        GD.Print("call GetNode to find it }");
        GD.Print(@"C:\", '"', "GetNode");
        GD.Print($"GetNode {_count}");
        /* GetNode("X");
           GetNodeOrNull("X"); */
        GD.Print($"{new Vector2 { X = GetNode<Node2D>("C").Position.X }}"); // flagged
        GD.Print($$"""{ {{GetNode<Label>("A").Text}} }"""); // flagged
        GD.Print($"""
            GetNode {{
            {GetNode("A")} // flagged
            """);
        GD.Print($@"GetNode
            {GetNode("A")}"); // flagged
        FindChild("B"); // flagged
    }

    public override void _PhysicsProcess(double delta) { GetNode("A"); } // flagged

    public override void _Input(InputEvent @event) { GetNode("A"); }
}
