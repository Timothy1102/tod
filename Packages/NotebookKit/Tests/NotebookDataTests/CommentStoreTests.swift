import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData

@MainActor
@Suite("Comments in the index")
struct CommentStoreTests {
    @Test func countedAndFoundBySearch() throws {
        let store = IndexStore(container: try IndexStore.makeContainer(name: "comments-\(UUID().uuidString)", inMemory: true))
        let todo = Todo(title: "Call the bank")
        try store.save(todo)
        try store.save(Todo(title: "Something else"))
        #expect(try store.search("tuesday").todos.isEmpty)

        try store.update(Todo.self, id: todo.id) { $0.addComment("They call back on Tuesday") }
        #expect(try store.search("bank tuesday").todos.map(\.recordID) == [todo.id])
        #expect(try store.search("bank tuesday").todos.first?.commentCount == 1)

        try store.update(Todo.self, id: todo.id) { $0.removeComment($0.comments[0].id) }
        #expect(try store.search("tuesday").todos.isEmpty)
    }

    @Test func picturesAreNotPartOfTheText() throws {
        let store = IndexStore(container: try IndexStore.makeContainer(name: "comments-\(UUID().uuidString)", inMemory: true))
        var todo = Todo(title: "Call the bank", body: "Ask\n\n![](../attachments/Todos/a.png)\n")
        todo.addComment("![](../attachments/Todos/b.png)")
        todo.addComment("See this\n\n![](../attachments/Todos/c.png)")
        try store.save(todo)
        #expect(try store.search("attachments").todos.isEmpty)
        let item = try #require(try store.search("ask").todos.first)
        #expect(item.notes == "Ask")
        #expect(item.pictureSources == ["../attachments/Todos/a.png"])
        #expect(item.commentCount == 2)
        #expect(item.commentText == "See this")
        #expect(item.commentPictureSources == ["../attachments/Todos/b.png", "../attachments/Todos/c.png"])
    }
}
