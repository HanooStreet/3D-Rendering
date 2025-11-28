#include <SDL3/SDL.h>
#include <SDL3/SDL_opengl.h>

bool checkQuit() {
	SDL_Event e;
	while (SDL_PollEvent(&e)) {
		if (e.type == SDL_EVENT_QUIT) {
			return false;
		}
		else if (e.type == SDL_EVENT_KEY_DOWN) {
	
			if (e.key.key == SDLK_ESCAPE) {
				return false;
			}
		}
	}
	
	return true;
}

void render(SDL_Window* window) {
	//glClear(GL_COLOR_BUFFER_BIT); Dont need because my quad covers whole screen
	glDrawArrays(GL_QUADS, 0, 4);
    SDL_GL_SwapWindow(window);
}