import { i18n } from "discourse-i18n";

// Next to the author's name. Only staff get to know which posts are marked.
const ShadowbanPostLabel = <template>
  {{#if @outletArgs.post.shadowbanned}}
    {{#if (isFirst @outletArgs.position)}}
      <span class="shadowban-post-label">{{i18n "shadowban.post_label"}}</span>
    {{/if}}
  {{/if}}
</template>;

// The outlet is there twice if posts show both the name and the username
function isFirst(position) {
  return position === "first";
}

export default ShadowbanPostLabel;
