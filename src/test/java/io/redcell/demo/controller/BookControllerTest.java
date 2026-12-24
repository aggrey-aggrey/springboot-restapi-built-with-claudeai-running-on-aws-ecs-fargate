package io.redcell.demo.controller;

import io.redcell.demo.model.Author;
import io.redcell.demo.model.Book;
import io.redcell.demo.repository.BookRepository;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.data.jpa.mapping.JpaMetamodelMappingContext;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.util.List;
import java.util.Optional;
import java.util.Set;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(BookController.class)
// @EnableJpaAuditing on the application class needs a JPA mapping context, which a web-only slice doesn't have
@MockBean(JpaMetamodelMappingContext.class)
class BookControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private BookRepository bookRepository;

    private static Book book(Long id, String title, String isbn) {
        Author author = new Author();
        author.setAuthorId(1L);
        author.setFirstName("Jane");
        author.setLastName("Austen");

        Book book = new Book();
        book.setBookId(id);
        book.setTitle(title);
        book.setIsbn(isbn);
        book.setPublicationYear(1813);
        book.setGenre("Classic");
        book.setPrice(new BigDecimal("12.99"));
        book.setAuthors(Set.of(author));
        return book;
    }

    @Test
    void getAllBooksReturnsBooksWithAuthors() throws Exception {
        when(bookRepository.findAll()).thenReturn(List.of(book(1L, "Pride and Prejudice", "9780141439518")));

        mockMvc.perform(get("/api/v1/books"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.length()").value(1))
                .andExpect(jsonPath("$[0].title").value("Pride and Prejudice"))
                .andExpect(jsonPath("$[0].price").value(12.99))
                .andExpect(jsonPath("$[0].authors[0].lastName").value("Austen"));
    }

    @Test
    void getBookByIdReturnsBook() throws Exception {
        when(bookRepository.findById(1L)).thenReturn(Optional.of(book(1L, "Pride and Prejudice", "9780141439518")));

        mockMvc.perform(get("/api/v1/books/1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.bookId").value(1))
                .andExpect(jsonPath("$.isbn").value("9780141439518"));
    }

    @Test
    void getBookByIdReturns404WhenMissing() throws Exception {
        when(bookRepository.findById(99L)).thenReturn(Optional.empty());

        mockMvc.perform(get("/api/v1/books/99"))
                .andExpect(status().isNotFound());
    }

    @Test
    void createBookSavesAndReturnsBook() throws Exception {
        when(bookRepository.save(any(Book.class))).thenAnswer(invocation -> {
            Book saved = invocation.getArgument(0);
            saved.setBookId(5L);
            return saved;
        });

        mockMvc.perform(post("/api/v1/books")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"title\":\"Beloved\",\"isbn\":\"9781400033416\",\"publicationYear\":1987,\"price\":15.50}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.bookId").value(5))
                .andExpect(jsonPath("$.title").value("Beloved"))
                .andExpect(jsonPath("$.price").value(15.50));

        verify(bookRepository).save(any(Book.class));
    }

    @Test
    void updateBookCopiesFieldsOntoExistingBook() throws Exception {
        when(bookRepository.findById(1L)).thenReturn(Optional.of(book(1L, "Pride and Prejudice", "9780141439518")));
        when(bookRepository.save(any(Book.class))).thenAnswer(invocation -> invocation.getArgument(0));

        mockMvc.perform(put("/api/v1/books/1")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"title\":\"Pride and Prejudice (Annotated)\",\"isbn\":\"9780141439518\","
                                + "\"publicationYear\":1813,\"genre\":\"Romance\",\"price\":9.99,\"authors\":[]}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.bookId").value(1))
                .andExpect(jsonPath("$.title").value("Pride and Prejudice (Annotated)"))
                .andExpect(jsonPath("$.genre").value("Romance"))
                .andExpect(jsonPath("$.price").value(9.99))
                .andExpect(jsonPath("$.authors.length()").value(0));
    }

    @Test
    void updateBookReturns404WhenMissing() throws Exception {
        when(bookRepository.findById(99L)).thenReturn(Optional.empty());

        mockMvc.perform(put("/api/v1/books/99")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"title\":\"Missing\"}"))
                .andExpect(status().isNotFound());

        verify(bookRepository, never()).save(any(Book.class));
    }

    @Test
    void deleteBookDeletesExistingBook() throws Exception {
        Book existing = book(1L, "Pride and Prejudice", "9780141439518");
        when(bookRepository.findById(1L)).thenReturn(Optional.of(existing));

        mockMvc.perform(delete("/api/v1/books/1"))
                .andExpect(status().isOk());

        verify(bookRepository).delete(existing);
    }

    @Test
    void deleteBookReturns404WhenMissing() throws Exception {
        when(bookRepository.findById(99L)).thenReturn(Optional.empty());

        mockMvc.perform(delete("/api/v1/books/99"))
                .andExpect(status().isNotFound());

        verify(bookRepository, never()).delete(any(Book.class));
    }
}
