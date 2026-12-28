import { i18n } from "discourse-i18n";

// Next to the author's name. Only staff get to know which posts are marked.
const ShadowbanPostLabel = <template>
  {{#if @outletArgs.post.shadowbanned}}
    <span class="shadowban-post-label">{{i18n "shadowban.post_label"}}</span>
  {{/if}}
</template>;

export default ShadowbanPostLabel;
