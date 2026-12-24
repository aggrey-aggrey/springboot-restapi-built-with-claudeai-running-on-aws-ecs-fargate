package io.redcell.demo.controller;

import io.redcell.demo.model.Author;
import io.redcell.demo.repository.AuthorRepository;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.data.jpa.mapping.JpaMetamodelMappingContext;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import java.time.LocalDate;
import java.util.List;
import java.util.Optional;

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

@WebMvcTest(AuthorController.class)
// @EnableJpaAuditing on the application class needs a JPA mapping context, which a web-only slice doesn't have
@MockBean(JpaMetamodelMappingContext.class)
class AuthorControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private AuthorRepository authorRepository;

    private static Author author(Long id, String firstName, String lastName) {
        Author author = new Author();
        author.setAuthorId(id);
        author.setFirstName(firstName);
        author.setLastName(lastName);
        author.setBirthDate(LocalDate.of(1775, 12, 16));
        author.setNationality("British");
        return author;
    }

    @Test
    void getAllAuthorsReturnsEveryAuthor() throws Exception {
        when(authorRepository.findAll()).thenReturn(List.of(
                author(1L, "Jane", "Austen"),
                author(2L, "George", "Orwell")));

        mockMvc.perform(get("/api/v1/authors"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.length()").value(2))
                .andExpect(jsonPath("$[0].lastName").value("Austen"))
                .andExpect(jsonPath("$[1].lastName").value("Orwell"));
    }

    @Test
    void getAuthorByIdReturnsAuthor() throws Exception {
        when(authorRepository.findById(1L)).thenReturn(Optional.of(author(1L, "Jane", "Austen")));

        mockMvc.perform(get("/api/v1/authors/1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.authorId").value(1))
                .andExpect(jsonPath("$.firstName").value("Jane"))
                .andExpect(jsonPath("$.birthDate").value("1775-12-16"));
    }

    @Test
    void getAuthorByIdReturns404WhenMissing() throws Exception {
        when(authorRepository.findById(99L)).thenReturn(Optional.empty());

        mockMvc.perform(get("/api/v1/authors/99"))
                .andExpect(status().isNotFound());
    }

    @Test
    void createAuthorSavesAndReturnsAuthor() throws Exception {
        when(authorRepository.save(any(Author.class))).thenAnswer(invocation -> {
            Author saved = invocation.getArgument(0);
            saved.setAuthorId(3L);
            return saved;
        });

        mockMvc.perform(post("/api/v1/authors")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"firstName\":\"Toni\",\"lastName\":\"Morrison\",\"nationality\":\"American\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.authorId").value(3))
                .andExpect(jsonPath("$.lastName").value("Morrison"));

        verify(authorRepository).save(any(Author.class));
    }

    @Test
    void updateAuthorCopiesFieldsOntoExistingAuthor() throws Exception {
        when(authorRepository.findById(1L)).thenReturn(Optional.of(author(1L, "Jane", "Austen")));
        when(authorRepository.save(any(Author.class))).thenAnswer(invocation -> invocation.getArgument(0));

        mockMvc.perform(put("/api/v1/authors/1")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"firstName\":\"J.\",\"lastName\":\"Austen\",\"birthDate\":\"1775-12-16\",\"nationality\":\"English\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.authorId").value(1))
                .andExpect(jsonPath("$.firstName").value("J."))
                .andExpect(jsonPath("$.nationality").value("English"));
    }

    @Test
    void updateAuthorReturns404WhenMissing() throws Exception {
        when(authorRepository.findById(99L)).thenReturn(Optional.empty());

        mockMvc.perform(put("/api/v1/authors/99")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"firstName\":\"Nobody\",\"lastName\":\"Here\"}"))
                .andExpect(status().isNotFound());

        verify(authorRepository, never()).save(any(Author.class));
    }

    @Test
    void deleteAuthorDeletesExistingAuthor() throws Exception {
        Author existing = author(1L, "Jane", "Austen");
        when(authorRepository.findById(1L)).thenReturn(Optional.of(existing));

        mockMvc.perform(delete("/api/v1/authors/1"))
                .andExpect(status().isOk());

        verify(authorRepository).delete(existing);
    }

    @Test
    void deleteAuthorReturns404WhenMissing() throws Exception {
        when(authorRepository.findById(99L)).thenReturn(Optional.empty());

        mockMvc.perform(delete("/api/v1/authors/99"))
                .andExpect(status().isNotFound());

        verify(authorRepository, never()).delete(any(Author.class));
    }
}
