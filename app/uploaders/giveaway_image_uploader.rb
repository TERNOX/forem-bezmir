# Fork-only (giveaways). Giveaway banners and prize pictures.
class GiveawayImageUploader < VotingImageUploader
  def store_dir
    "uploads/giveaways/#{model.class.to_s.underscore}/#{mounted_as}/#{model.id}"
  end
end
