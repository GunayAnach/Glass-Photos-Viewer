using GlassPhotoViewer.Core;

namespace GlassPhotoViewer.Core.Tests;

public sealed class PhotoCollectionTests : IDisposable
{
    private readonly string _directory = Path.Combine(Path.GetTempPath(), $"glass-photos-{Guid.NewGuid():N}");

    public PhotoCollectionTests()
    {
        Directory.CreateDirectory(_directory);
    }

    [Fact]
    public void OpenSelectedPhotoLoadsSupportedNeighboursInNaturalOrder()
    {
        var first = CreateFile("photo1.jpg");
        var selected = CreateFile("photo2.jpg");
        var tenth = CreateFile("photo10.jpg");
        CreateFile("notes.txt");

        var collection = PhotoCollection.Open(selected);

        Assert.Equal(new[] { first, selected, tenth }, collection.Files);
        Assert.Equal(1, collection.CurrentIndex);
        Assert.Equal(selected, collection.CurrentPath);
    }

    [Fact]
    public void NavigationStopsAtFolderBoundaries()
    {
        var first = CreateFile("one.jpg");
        var second = CreateFile("two.jpg");
        var collection = PhotoCollection.Open(first);

        Assert.False(collection.MovePrevious());
        Assert.Equal(first, collection.CurrentPath);
        Assert.True(collection.MoveNext());
        Assert.Equal(second, collection.CurrentPath);
        Assert.False(collection.MoveNext());
        Assert.Equal(second, collection.CurrentPath);
    }

    [Fact]
    public void RenameCurrentPersistsAndPreservesExtension()
    {
        var selected = CreateFile("before.jpg");
        var collection = PhotoCollection.Open(selected);

        var renamed = collection.RenameCurrent("after");

        Assert.Equal(Path.Combine(_directory, "after.jpg"), renamed);
        Assert.Equal(renamed, collection.CurrentPath);
        Assert.False(File.Exists(selected));
        Assert.True(File.Exists(renamed));
    }

    [Fact]
    public void RenameCurrentToItsExistingNameIsASuccessfulNoOp()
    {
        var selected = CreateFile("unchanged.jpg");
        File.WriteAllText(selected, "original contents");
        var collection = PhotoCollection.Open(selected);

        var result = collection.RenameCurrent("unchanged");

        Assert.Equal(selected, result);
        Assert.Equal(selected, collection.CurrentPath);
        Assert.Equal("original contents", File.ReadAllText(selected));
    }

    [Fact]
    public void RemovingCurrentPhotoSelectsTheNextNeighbour()
    {
        CreateFile("photo1.jpg");
        var selected = CreateFile("photo2.jpg");
        var next = CreateFile("photo3.jpg");
        var collection = PhotoCollection.Open(selected);
        File.Delete(selected);

        var replacement = collection.RemoveCurrentAfterDeletion();

        Assert.Equal(next, replacement);
        Assert.Equal(next, collection.CurrentPath);
        Assert.Equal(2, collection.Files.Count);
    }

    [Fact]
    public void OpeningAFolderSelectsItsFirstSupportedPhoto()
    {
        var first = CreateFile("photo2.jpg");
        CreateFile("photo10.jpg");
        CreateFile("notes.txt");

        var collection = PhotoCollection.OpenDirectory(_directory);

        Assert.Equal(first, collection.CurrentPath);
        Assert.Equal(2, collection.Files.Count);
        Assert.Equal(0, collection.CurrentIndex);
    }

    [Fact]
    public void OpeningSvgIncludesItInFolderNavigation()
    {
        var first = CreateFile("drawing1.svg");
        var second = CreateFile("drawing2.svg");
        CreateFile("notes.txt");

        var collection = PhotoCollection.Open(second);

        Assert.Equal(new[] { first, second }, collection.Files);
        Assert.Equal(second, collection.CurrentPath);
        Assert.False(collection.MoveNext());
        Assert.True(collection.MovePrevious());
        Assert.Equal(first, collection.CurrentPath);
    }

    [Fact]
    public void OpeningFolderIncludesSvgFilesInNaturalOrder()
    {
        var first = CreateFile("drawing2.svg");
        CreateFile("drawing10.svg");

        var collection = PhotoCollection.OpenDirectory(_directory);

        Assert.Equal(first, collection.CurrentPath);
        Assert.Equal(2, collection.Files.Count);
    }

    private string CreateFile(string name)
    {
        var path = Path.Combine(_directory, name);
        File.WriteAllBytes(path, []);
        return path;
    }

    public void Dispose()
    {
        Directory.Delete(_directory, recursive: true);
    }
}
