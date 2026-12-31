#nullable enable
namespace PhysicsCs.Tests;

using System.Linq;
using System.Collections.Generic;
using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twins of the physics templates against the numbers tests/physics/physics.gd gives for the GDScript ones under
// GodotPhysics (checked by tests/Test-Physics.ps1): DebrisPool's cap, recycling, shrinking, parking and shatter; Impacts'
// surfaces from the Footsteps table and its caps; Vehicle's stiffness and narrowing, its righting and braking.
[TestSuite]
[RequireGodotRuntime]
public class PhysicsTest
{
    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    static async Task Ticks(int n)
    {
        for (int i = 0; i < n; i++) await Tree.ToSignal(Tree, SceneTree.SignalName.PhysicsFrame);
    }

    static CollisionShape3D Box(Vector3 size) => new() { Shape = new BoxShape3D { Size = size } };

    static Node3D World(bool floor = true)
    {
        var world = new Node3D();
        Tree.Root.AddChild(world);
        if (floor)
        {
            var ground = new StaticBody3D { Position = new Vector3(0, -0.5f, 0) };
            ground.AddChild(Box(new Vector3(2000, 1, 2000)));
            world.AddChild(ground);
        }
        return world;
    }

    [TestCase(Timeout = 60000)]
    public async Task DebrisPoolCapsRecyclesAndShatters()
    {
        var world = World();
        var pool = new DebrisPool { Capacity = 8, Lifetime = 2.0f };
        world.AddChild(pool);
        int recycled = 0;
        pool.Recycled += _ => recycled++;
        var mesh = new BoxMesh { Size = new Vector3(0.3f, 0.3f, 0.3f) };
        var shape = new BoxShape3D { Size = mesh.Size };
        RigidBody3D? first = null;
        for (int i = 0; i < 20; i++)
        {
            var body = pool.Spawn(mesh, shape, new Transform3D(Basis.Identity, new Vector3(i * 0.5f, 1, 0)), new Vector3(0, 2, 0));
            if (i == 0) first = body;
            await Ticks(1);
        }
        AssertThat(pool.ActiveCount()).IsEqual(8);
        AssertThat(recycled).IsEqual(12);
        AssertThat(pool.GetChildCount()).IsEqual(8);
        // The first body was taken again by the 9th and 17th spawns.
        AssertThat(Mathf.Snapped(first!.GlobalPosition.X, 0.1f)).IsEqual(8.0f);
        await Ticks(96);
        AssertThat(Mathf.Abs(first.GetChild<Node3D>(0).Scale.X - 0.67f)).IsLess(0.02f);
        await Ticks(30);
        AssertThat(pool.ActiveCount()).IsEqual(0);
        AssertThat(first.Freeze && !first.Visible && first.CollisionLayer == 0).IsTrue();

        var cut = new Node3D();
        var cellMesh = new BoxMesh { Size = new Vector3(0.5f, 0.5f, 0.5f) };
        foreach (float x in new[] { -0.25f, 0.25f })
            foreach (float y in new[] { -0.25f, 0.25f })
                foreach (float z in new[] { -0.25f, 0.25f })
                {
                    var cell = new MeshInstance3D { Mesh = cellMesh, Position = new Vector3(x, y, z) };
                    cut.AddChild(cell);
                    cell.Owner = cut;
                }
        var pieces = new PackedScene();
        pieces.Pack(cut);
        cut.Free();
        var whole = new StaticBody3D { Position = new Vector3(0, 3, 0) };
        whole.AddChild(Box(Vector3.One));
        world.AddChild(whole);
        pool.Lifetime = 5.0f;
        AssertThat(pool.Shatter(whole, pieces, new Vector3(-1, 2, -1), 4.0f)).IsEqual(8);
        await Ticks(1);
        float fastest = 0;
        foreach (var child in pool.GetChildren())
            if (child is RigidBody3D body && body.Visible) fastest = Mathf.Max(fastest, body.LinearVelocity.Length());
        AssertThat(pool.ActiveCount()).IsEqual(8);
        AssertThat(!whole.Visible && whole.CollisionLayer == 0).IsTrue();
        AssertThat(Mathf.Abs(fastest - 3.9f)).IsLess(0.1f);
        await Ticks(150);
        int resting = 0;
        foreach (var child in pool.GetChildren())
            if (child is RigidBody3D body && body.Visible && Mathf.Abs(body.GlobalPosition.Y - 0.25f) < 0.05f) resting++;
        AssertThat(resting).IsEqual(8);

        // The same cut on a box scaled 2: unscaled bodies, meshes at 2, resting at 0.5 m.
        pool.Free();
        pool = new DebrisPool { Capacity = 8, Lifetime = 10.0f };
        world.AddChild(pool);
        var big = new StaticBody3D { Position = new Vector3(20, 3, 0), Scale = new Vector3(2, 2, 2) };
        big.AddChild(Box(Vector3.One));
        world.AddChild(big);
        pool.Shatter(big, pieces, new Vector3(20, 0, 0), 1.0f);
        await Ticks(180);
        foreach (var child in pool.GetChildren())
        {
            var body = (RigidBody3D)child;
            AssertThat(Mathf.Abs(body.GlobalPosition.Y - 0.5f)).IsLess(0.03f);
            AssertThat(Mathf.Abs(body.GlobalBasis.Scale.X - 1.0f)).IsLess(0.01f);
            AssertThat(Mathf.Abs(body.GetChild<Node3D>(0).Scale.X - 2.0f)).IsLess(0.01f);
        }

        // Two pieces dropped one on the other: debris passes through debris.
        pool.Free();
        pool = new DebrisPool { Capacity = 2 };
        world.AddChild(pool);
        pool.Spawn(mesh, shape, new Transform3D(Basis.Identity, new Vector3(40, 0.5f, 0)));
        pool.Spawn(mesh, shape, new Transform3D(Basis.Identity, new Vector3(40, 1.5f, 0)));
        await Ticks(120);
        foreach (var child in pool.GetChildren())
            AssertThat(Mathf.Abs(((RigidBody3D)child).GlobalPosition.Y - 0.15f)).IsLess(0.02f);
        world.Free();
    }

    [TestCase(Timeout = 60000)]
    public async Task ImpactsReadTheFootstepsTableAndCap()
    {
        var world = World(floor: false);
        var impacts = new Impacts { MaxDecals = 4, MaxVoices = 3, MaxBursts = 5 };
        world.AddChild(impacts);
        var burst = new CpuParticles3D { Amount = 4, Lifetime = 0.2 };
        var burstScene = new PackedScene();
        burstScene.Pack(burst);
        burst.Free();
        var texture = new GradientTexture2D();
        var noise = new AudioStreamGenerator();
        impacts.Particles = new Godot.Collections.Dictionary<StringName, PackedScene> { ["metal"] = burstScene, ["default"] = burstScene };
        impacts.Decals = new Godot.Collections.Dictionary<StringName, Texture2D> { ["metal"] = texture, ["wood"] = texture };
        impacts.Sounds = new Godot.Collections.Dictionary<StringName, AudioStream> { ["metal"] = noise, ["wood"] = noise, ["stone"] = noise, ["default"] = noise };
        var metal = new StaticBody3D();
        metal.SetMeta("surface", "metal");
        var wood = new StaticBody3D();
        wood.AddToGroup("wood");
        var stone = new StaticBody3D { PhysicsMaterialOverride = new PhysicsMaterial { ResourceName = "stone" } };
        foreach (var body in new[] { metal, wood, stone }) world.AddChild(body);
        AssertThat((string)impacts.Hit(metal, Vector3.Zero, Vector3.Up)).IsEqual("metal");
        AssertThat((string)impacts.Hit(wood, Vector3.Zero, Vector3.Up)).IsEqual("wood");
        AssertThat((string)impacts.Hit(stone, Vector3.Zero, Vector3.Up)).IsEqual("stone");
        for (int i = 0; i < 20; i++) impacts.Hit(metal, new Vector3(i, 0, 0), Vector3.Back);
        AssertThat(impacts.BurstCount()).IsEqual(5);
        AssertThat(impacts.DecalCount()).IsEqual(4);
        AssertThat(impacts.VoiceCount()).IsEqual(3);
        Decal? decal = null;
        foreach (var child in impacts.GetChildren())
            if (child is Decal d) { decal = d; break; }
        // Facing out of the surface it hit: it projects along its -Y, into the wall.
        AssertThat(Mathf.Snapped(-decal!.GlobalBasis.Y.Dot(Vector3.Forward), 0.01f)).IsEqual(1.0f);
        await Ticks(60);
        AssertThat(impacts.BurstCount()).IsEqual(0);
        var quiet = new Impacts { Decals = impacts.Decals, Sounds = impacts.Sounds, MaxDecals = 0, MaxVoices = 0 };
        world.AddChild(quiet);
        AssertThat((string)quiet.Hit(metal, Vector3.Zero, Vector3.Up)).IsEqual("metal");
        AssertThat(quiet.DecalCount()).IsEqual(0);
        AssertThat(quiet.VoiceCount()).IsEqual(0);
        world.Free();
    }

    static Vehicle Car(Node3D world, float roll = 0.1f, float stiffness = 40.0f, float steerAtSpeed = 0.4f, float mass = 1200.0f)
    {
        var car = new Vehicle { Mass = mass, RollInfluence = roll, Stiffness = stiffness, SteerAtSpeed = steerAtSpeed, Position = new Vector3(0, 1, 0) };
        car.AddChild(Box(new Vector3(1.8f, 0.8f, 4.2f)));
        foreach (float x in new[] { -0.8f, 0.8f })
            foreach (float z in new[] { -1.4f, 1.4f })
                car.AddChild(new VehicleWheel3D { Position = new Vector3(x, -0.3f, z), WheelRadius = 0.35f, UseAsTraction = z < 0, UseAsSteering = z > 0 });
        world.AddChild(car);
        return car;
    }

    // Full lock from the fifth second to the fifteenth, then rolling to a stop: where it rested, the most roll, and how
    // many times it was righted.
    static async Task<(float Height, float Roll, int Righted)> Turn(float stiffness, float steerAtSpeed)
    {
        var world = World();
        var car = Car(world, 0.1f, stiffness, steerAtSpeed);
        int righted = 0;
        car.Righted += () => righted++;
        await Ticks(120);
        float rest = car.Position.Y;
        float roll = 0;
        for (int i = 0; i < 1200; i++)
        {
            car.Throttle = i < 900 ? 1 : 0;
            car.Steer = i > 300 && i < 900 ? -1 : 0;
            await Ticks(1);
            roll = Mathf.Max(roll, Mathf.Abs(Mathf.RadToDeg(Mathf.Asin(Mathf.Clamp(car.GlobalBasis.X.Y, -1, 1)))));
        }
        world.Free();
        return (rest, roll, righted);
    }

    [TestCase(Timeout = 180000)]
    public async Task VehicleStaysOnItsWheels()
    {
        var asIs = await Turn(40.0f, 0.4f);
        AssertThat(Mathf.Abs(asIs.Height - 0.7f)).IsLess(0.01f);
        AssertThat(Mathf.Abs(asIs.Roll - 3.0f)).IsLess(0.5f);
        AssertThat(asIs.Righted).IsEqual(0);
        var noNarrowing = await Turn(40.0f, 1.0f);
        AssertThat(noNarrowing.Roll).IsGreater(80.0f);
        AssertThat(noNarrowing.Righted).IsGreaterEqual(1);
        var soft = await Turn(5.88f, 0.4f);
        AssertThat(soft.Height).IsLessEqual(0.4f);

        // A heavy car: Godot's SuspensionMaxForce cannot lift it, Vehicle raises it with the mass.
        var world = World();
        var heavy = Car(world, mass: 3000.0f);
        await Ticks(120);
        AssertThat(Mathf.Abs(heavy.Position.Y - 0.7f)).IsLess(0.01f);
        AssertThat(Mathf.Abs(heavy.GetChildren().OfType<VehicleWheel3D>().First().SuspensionMaxForce - 29400.0f)).IsLess(100.0f);
        world.Free();

        world = World();
        var upside = Car(world);
        upside.RotateZ(Mathf.Pi);
        upside.Position = new Vector3(0, 1.5f, 0);
        int at = -1;
        int tick = 0;
        upside.Righted += () => at = tick;
        for (int i = 0; i < 300; i++)
        {
            tick = i + 1;
            await Ticks(1);
        }
        AssertThat(Mathf.Abs(at - 150)).IsLessEqual(3);
        AssertThat(upside.GlobalBasis.Y.Y).IsGreater(0.99f);
        world.Free();

        world = World();
        var car = Car(world);
        await Ticks(120);
        float top = 0;
        for (int i = 0; i < 900; i++)
        {
            car.Throttle = 1;
            await Ticks(1);
            top = Mathf.Max(top, car.LinearVelocity.Length());
        }
        car.Throttle = 0;
        car.Braking = 1;
        var from = car.GlobalPosition;
        int stop = -1;
        for (int i = 0; i < 900; i++)
        {
            await Ticks(1);
            if (car.LinearVelocity.Length() < 0.5f)
            {
                stop = i + 1;
                break;
            }
        }
        AssertThat(Mathf.Abs(top - 20.3f)).IsLess(0.2f);
        AssertThat(Mathf.Abs((car.GlobalPosition - from).Length() - 24.0f)).IsLess(0.5f);
        AssertThat(Mathf.Abs(stop / 60.0f - 2.43f)).IsLess(0.05f);
        world.Free();
    }
}