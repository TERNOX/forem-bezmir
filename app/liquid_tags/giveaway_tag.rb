# Fork-only: {% giveaway winter-2026 %} (or {% embed %} with the address of the
# giveaway's page) puts a card that leads to the giveaway into a post or a comment.
#
# The card becomes part of saved HTML that nobody renders again, so it says nothing
# that changes: no dates, no number of games, no status, nothing about the reader. A
# raffle has its own words, which are as true after the draw as before it.
# Giveaways::RefreshEmbedsWorker renders it anew when the title, the picture or the
# address changes and when the giveaway is deleted.
class GiveawayTag < LiquidTagBase
  PARTIAL = "liquids/giveaway".freeze
  LINK = %r{\A(?:https?://(?<host>[^/\s]+))?/giveaways/(?<slug>[0-9a-z\-_]+)/?(?:[?#]\S*)?\z}i

  # What {% embed %} asks. Not simply LINK: other sites have /giveaways/ pages too.
  module OwnLink
    def self.match?(link)
      GiveawayTag.slug_in(link).present?
    end
  end

  # @return [String, nil] the slug when it is a link to a giveaway on this site
  def self.slug_in(link)
    match = LINK.match(link.to_s)
    return unless match
    return if match[:host] && own_domains.exclude?(match[:host].downcase)

    match[:slug].downcase.then { |slug| slug unless slug.in?(Giveaway::RESERVED_SLUGS) }
  end

  def self.own_domains
    Subforem.cached_domains + [Settings::General.app_domain]
  end

  # Where the giveaway is embedded. The references keep what the author typed, in any case.
  def self.references(slug)
    LiquidEmbedReference.where(tag_name: "giveaway").where("LOWER(url) = ?", slug).or(
      LiquidEmbedReference.where(tag_name: %w[giveaway embed])
        .where("url ILIKE ?", "%/giveaways/#{LiquidEmbedReference.sanitize_sql_like(slug)}%"),
    )
  end

  def initialize(_tag_name, markup, parse_context)
    super
    @markup = strip_tags(markup)
    @slug = self.class.slug_in(@markup) || @markup.downcase
    found = Giveaway.find_by(slug: @slug)
    # nil: the card says that there is no such giveaway any more.
    @giveaway = found if found&.page? && found&.published_at
    return if @giveaway && Giveaways::Access.visible?(user, @giveaway)
    return if embedded_before?

    raise StandardError, problem(found)
  end

  def render(_context)
    ApplicationController.render(partial: PARTIAL, locals: { giveaway: @giveaway })
  end

  private

  def user
    parse_context.partial_options[:user]
  end

  # Every save renders the whole text again. A post that already had this card must
  # not become impossible to edit because the giveaway was deleted since, or because
  # giveaways are switched off now.
  def embedded_before?
    return false if @slug.blank?

    saved_text = parse_context.partial_options[:source].try(:body_markdown_in_database).to_s
    saved_text.match?(%r{(?:\{%\s*giveaway\s+|/giveaways/)#{Regexp.escape(@slug)}(?![0-9a-z\-_])}i) ||
      # A preview doesn't know the post it is made for.
      LiquidEmbedReference.exists?(tag_name: %w[giveaway embed], url: @markup)
  end

  # Only people who manage the giveaway learn more than "not found".
  def problem(giveaway)
    if giveaway.nil? || !Giveaways::Access.manage?(user, giveaway)
      I18n.t("liquid_tags.giveaway_tag.not_found")
    else
      I18n.t("liquid_tags.giveaway_tag.not_published")
    end
  end
end

Liquid::Template.register_tag("giveaway", GiveawayTag)
UnifiedEmbed.register(GiveawayTag, regexp: GiveawayTag::OwnLink, skip_validation: true, first: true)
